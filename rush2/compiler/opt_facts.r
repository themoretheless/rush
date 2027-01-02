// Facts: what branches and checks tell about integers behind them, and what follows.
//
// For the time of the pass a value gets a new name where something is learned about it: a pi row
// (O_PI) says "a + x cc b" for its operand a. Then
//   1. every integer gets a range of signed numbers (optimistic, widened at loops),
//   2. prove(v, u, c) finds out whether v <= u + c holds by following definitions; loops count
//      as induction,
//   3. checks that cannot fail, comparisons with one outcome and roundabout operations go.
// At the end the new names disappear again.

fn O_PI() -> int { return 8 }

struct FactWork {
    cur: Ints,                          // value to the name it has at the current place, -1 = its own
    undo: Ints, marks: Ints, path: Ints, // the way back: (value, name) pairs; blocks above the current one
    pis: Ints,                          // all pi rows
    lo: Ints, hi: Ints,                 // range of a value, empty when lo > hi
    nlo: int, nhi: int,                 // answer of the range functions
    av: Ints, au: Ints, ac: Ints,       // claims about phis that are being proved: v <= u + c
    steps: int,                         // of the current proof
    one: int, zero: int, zero64: int    // constants 1, 0 and 0 as i64 of the function, -1 = not made yet
}

fn ft_new() -> FactWork {
    return FactWork {
        cur: ints_new(4096), undo: ints_new(256), marks: ints_new(256), path: ints_new(256), pis: ints_new(1024), lo: ints_new(4096), hi: ints_new(4096),
        nlo: 0, nhi: 0, av: ints_new(16), au: ints_new(16), ac: ints_new(16), steps: 0, one: 0 - 1, zero: 0 - 1, zero64: 0 - 1
    }
}

// ---- names --------------------------------------------------------------------------------
// The value that has taken the place of v while the uses of v are not redirected yet
fn live(m: Ir, v: int) -> int {
    mut p = v
    while m.ins.fwd[p] != p { p = m.ins.fwd[p] }
    return p
}

// The value a chain of names stands for
fn ft_key(m: Ir, v: int) -> int {
    mut p = live(m, v)
    while m.ins.op[p] == O_PI() { p = live(m, m.ins.a[p]) }
    return p
}

fn ft_name(o: Opt, v: int) -> int {
    if v < 0 { return v }
    let n = o.ft.cur.d[v]
    if n < 0 { return v }
    return n
}

fn ft_rename(mut o: Opt, v: int, name: int) {
    ints_push(o.ft.undo, v)
    ints_push(o.ft.undo, o.ft.cur.d[v])
    o.ft.cur.d[v] = name
}

fn ft_back(mut o: Opt, mark: int) {
    while o.ft.undo.n > mark {
        let old = ints_pop(o.ft.undo)
        let v = ints_pop(o.ft.undo)
        o.ft.cur.d[v] = old
    }
}

fn ft_room(mut o: Opt, m: Ir) {
    ints_to(o.ft.cur, m.ins.n, 0 - 1)
    ints_to(o.ft.lo, m.ins.n, MAX64())
    ints_to(o.ft.hi, m.ins.n, MIN64())
}

// From here on v + off cc b holds; the new name stands in front of `at`
fn ft_note(mut m: Ir, mut o: Opt, at: int, v: int, off: int, cc: int, b: int) {
    let key = ft_key(m, v)
    if is_constant(m, key) || m.ins.ty[key] > T_I64() { return }
    let p = put_in(m, at, O_PI(), m.ins.ty[key], ft_name(o, key), ft_name(o, ft_key(m, b)), off, cc)
    ft_room(o, m)
    o.ft.cur.d[p] = 0 - 1
    ints_push(o.ft.pis, p)
    ft_rename(o, key, p)
}

// A constant at the start of the function, with its range
fn ft_const(mut m: Ir, mut o: Opt, ty: int, x: int) -> int {
    let v = put_number(m, m.blk.first[o.g.order.d[0]], ty, x)
    ft_room(o, m)
    o.ft.cur.d[v] = 0 - 1
    o.ft.lo.d[v] = m.ins.x[v]
    o.ft.hi.d[v] = m.ins.x[v]
    return v
}

fn ft_bool(mut m: Ir, mut o: Opt, truth: bool) -> int {
    let have = if truth { o.ft.one } else { o.ft.zero }
    if have >= 0 { return have }
    let v = ft_const(m, o, T_I32(), b2i(truth))
    if truth { o.ft.one = v } else { o.ft.zero = v }
    return v
}

// Condition c is known to be true (not 0) or false (0) from `at` on
fn ft_learn(mut m: Ir, mut o: Opt, at: int, cond: int, truth: bool, depth: int) {
    let c = ft_key(m, cond)
    let op = m.ins.op[c]
    if op == O_CONST() { return }
    if !truth || is_bool(m, c) { ft_rename(o, c, ft_bool(m, o, truth)) }
    if depth == 0 { return }
    if (op == O_AND() && truth) || (op == O_OR() && !truth) {
        ft_learn(m, o, at, m.ins.a[c], truth, depth - 1)
        ft_learn(m, o, at, m.ins.b[c], truth, depth - 1)
        return
    }
    if is_opc(m, c, O_XOR()) {
        if right_num(m, c) == 1 && is_bool(m, m.ins.a[c]) { ft_learn(m, o, at, m.ins.a[c], !truth, depth - 1) }
        return
    }
    if op != O_ICMP() { return }
    let cc = if truth { m.ins.k[c] & 255 } else { cond_not(m.ins.k[c] & 255) }
    let a = m.ins.a[c]
    let b = m.ins.b[c]
    ft_note(m, o, at, a, 0, cc, b)
    ft_note(m, o, at, b, 0, cond_swap(cc), a)
    ft_note_below(m, o, at, a, cc, b)
    ft_note_below(m, o, at, b, cond_swap(cc), a)
}

// v cc b where v is y + constant: tells something about y as well
fn ft_note_below(mut m: Ir, mut o: Opt, at: int, v: int, cc: int, b: int) {
    let key = ft_key(m, v)
    let op = m.ins.op[key]
    if op == O_ADD() || op == O_SADDT() {
        if is_constant(m, m.ins.b[key]) { ft_note(m, o, at, m.ins.a[key], right_num(m, key), cc, b) }
    }
}

// What follows from the way into block b, which has one predecessor
fn ft_enter(mut m: Ir, mut o: Opt, b: int, p: int, at: int) {
    let t = m.blk.last[p]
    let op = m.ins.op[t]
    if op == O_BR() {
        if m.ins.b[t] != m.ins.c[t] { ft_learn(m, o, at, m.ins.a[t], m.ins.b[t] == b, 4) }
    } else if op == O_SWITCH() {
        if m.ins.c[t] == b { return }
        mut only = 0 - 1
        mut i = 0
        while i < m.ins.x[t] {
            if m.pool.d[m.ins.b[t] + 2 * i + 1] == b { only = if only == 0 - 1 { i } else { 0 - 2 } }
            i += 1
        }
        if only < 0 { return }
        ft_note(m, o, at, m.ins.a[t], 0, C_EQ(), ft_const(m, o, T_I64(), m.pool.d[m.ins.b[t] + 2 * only]))
    }
}

fn ft_rename_uses(mut m: Ir, o: Opt, v: int) {
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        let u = use_at(m, v, i)
        if u >= 0 {
            // Only constants and names made by this pass stand for others
            let to = ft_name(o, u)
            if to != u { set_use(m, v, i, to) }
        }
        i += 1
    }
}

// Operands of phis that arrive from b. An edge from a branch to a block with other ways in has
// no place of its own: its facts get names in front of the branch that only the phis use.
fn ft_edges(mut m: Ir, mut o: Opt, b: int) {
    let t = m.blk.last[b]
    let n = n_succ(m, b)
    mut j = 0
    while j < n {
        let s = succ_at(m, b, j)
        if has_phis(m, s) {
            let mark = o.ft.undo.n
            if m.ins.op[t] == O_BR() && n_preds(o.g, s) > 1 { if m.ins.b[t] != m.ins.c[t] { ft_learn(m, o, t, m.ins.a[t], m.ins.b[t] == s, 4) } }
            mut v = m.blk.first[s]
            while v >= 0 && m.ins.op[v] == O_PHI() {
                mut p = m.ins.a[v]
                let end = p + 2 * m.ins.b[v]
                while p < end {
                    if m.pool.d[p] == b { m.pool.d[p + 1] = ft_name(o, m.pool.d[p + 1]) }
                    p += 2
                }
                v = m.ins.nx[v]
            }
            ft_back(o, mark)
        }
        j += 1
    }
}

fn ft_names(mut m: Ir, mut o: Opt) {
    o.ft.undo.n = 0
    o.ft.marks.n = 0
    o.ft.path.n = 0
    o.ft.pis.n = 0
    o.ft.one = 0 - 1
    o.ft.zero = 0 - 1
    o.ft.zero64 = 0 - 1
    mut i = 0
    while i < o.g.tree.n {
        let b = o.g.tree.d[i]
        while o.ft.path.n > 0 && !dominates(o.g, o.ft.path.d[max2(o.ft.path.n - 1, 0)], b) {
            ints_pop(o.ft.path)
            ft_back(o, ints_pop(o.ft.marks))
        }
        ints_push(o.ft.path, b)
        ints_push(o.ft.marks, o.ft.undo.n)
        mut v = m.blk.first[b]
        while m.ins.op[v] == O_PHI() { v = m.ins.nx[v] }
        if n_preds(o.g, b) == 1 { ft_enter(m, o, b, pred_at(o.g, b, 0), v) }
        while v >= 0 {
            let next = m.ins.nx[v]
            let op = m.ins.op[v]
            ft_rename_uses(m, o, v)
            if op == O_CHK() { ft_learn(m, o, next, m.ins.a[v], true, 4) }
            if op == O_CHKIDX() {
                let a = m.ins.a[v]
                let n = m.ins.b[v]
                ft_note(m, o, next, a, 0, C_GE(), ft_zero64(m, o))
                ft_note(m, o, next, a, 0, C_LT(), n)
                ft_note(m, o, next, n, 0, C_GT(), a)
                ft_note_below(m, o, next, a, C_LT(), n)
            }
            if op == O_EXTENT() {
                ft_note(m, o, next, m.ins.b[v], 0, C_GE(), ft_zero64(m, o))
                ft_note(m, o, next, m.ins.b[v], 0, C_LE(), ft_const(m, o, T_I64(), (1 << 48) / m.ins.x[v]))
            }
            v = next
        }
        ft_edges(m, o, b)
        i += 1
    }
    ft_back(o, 0)
}

fn ft_zero64(mut m: Ir, mut o: Opt) -> int {
    if o.ft.zero64 < 0 { o.ft.zero64 = ft_const(m, o, T_I64(), 0) }
    return o.ft.zero64
}

// ---- arithmetic with ranges -------------------------------------------------------------------
fn ft_min(ty: int) -> int { return if ty == T_I32() { 0 - 2147483648 } else { MIN64() } }
fn ft_max(ty: int) -> int { return if ty == T_I32() { 2147483647 } else { MAX64() } }

fn sum_wraps(a: int, b: int) -> bool {
    let s = a + b
    return ((a ^ s) & (b ^ s)) < 0
}
fn sum_near(a: int, b: int) -> int {
    if sum_wraps(a, b) { return if a < 0 { MIN64() } else { MAX64() } }
    return a + b
}
fn diff_wraps(a: int, b: int) -> bool { return ((a ^ b) & (a ^ (a - b))) < 0 }
fn diff_near(a: int, b: int) -> int {
    if diff_wraps(a, b) { return if a < 0 { MIN64() } else { MAX64() } }
    return a - b
}
fn mul_wraps64(a: int, b: int) -> bool { return smulh64(a, b) != (a * b) >> 63 }
fn mul_near(a: int, b: int) -> int {
    if mul_wraps64(a, b) { return if (a ^ b) < 0 { MIN64() } else { MAX64() } }
    return a * b
}

fn ft_is(mut o: Opt, lo: int, hi: int) {
    o.ft.nlo = lo
    o.ft.nhi = hi
}
fn ft_any(mut o: Opt, ty: int) { ft_is(o, ft_min(ty), ft_max(ty)) }
fn ft_like(mut o: Opt, v: int) { ft_is(o, o.ft.lo.d[v], o.ft.hi.d[v]) }

// A result between lo and hi, which are exact when `wraps` is false. Without a check a result
// that may leave the type can be anything
fn ft_result(mut o: Opt, ty: int, lo: int, hi: int, wraps: bool, checked: bool) {
    if checked {
        ft_is(o, max2(lo, ft_min(ty)), min2(hi, ft_max(ty)))
    } else if wraps || lo < ft_min(ty) || hi > ft_max(ty) {
        ft_any(o, ty)
    } else {
        ft_is(o, lo, hi)
    }
}

fn ft_lo(o: Opt, v: int) -> int { return o.ft.lo.d[v] }
fn ft_hi(o: Opt, v: int) -> int { return o.ft.hi.d[v] }

fn ft_product(mut o: Opt, ty: int, a: int, b: int, checked: bool) {
    let la = ft_lo(o, a)
    let ha = ft_hi(o, a)
    let lb = ft_lo(o, b)
    let hb = ft_hi(o, b)
    let p = mul_near(la, lb)
    let q = mul_near(la, hb)
    let r = mul_near(ha, lb)
    let s = mul_near(ha, hb)
    let wraps = mul_wraps64(la, lb) || mul_wraps64(la, hb) || mul_wraps64(ha, lb) || mul_wraps64(ha, hb)
    ft_result(o, ty, min2(min2(p, q), min2(r, s)), max2(max2(p, q), max2(r, s)), wraps, checked)
    // A checked product by a positive constant is a multiple of it.
    // Saturation at the type bounds may include unreachable endpoints.
    if checked {
        let c = if la == ha { la } else { if lb == hb { lb } else { 0 } }
        if c > 1 {
            if o.ft.nlo == ft_min(ty) { o.ft.nlo -= o.ft.nlo % c }
            if o.ft.nhi == ft_max(ty) { o.ft.nhi -= o.ft.nhi % c }
        }
    }
}

// Is x + off cc y stated directly by one of the names of x or y? 2 = below, 1 = not above, 0 = nothing
fn ft_below(m: Ir, o: Opt, x: int, y: int) -> int {
    mut best = 0
    let ky = ft_key(m, y)
    let kx = ft_key(m, x)
    mut p = live(m, x)
    mut n = 0
    while m.ins.op[p] == O_PI() && n < 6 {
        if m.ins.x[p] == 0 && ft_key(m, m.ins.b[p]) == ky {
            let cc = m.ins.k[p]
            if cc == C_LT() || (cc == C_ULT() && ft_lo(o, m.ins.b[p]) >= 0) { best = 2 }
            if best == 0 && (cc == C_LE() || cc == C_EQ()) { best = 1 }
        }
        p = live(m, m.ins.a[p])
        n += 1
    }
    p = live(m, y)
    n = 0
    while m.ins.op[p] == O_PI() && n < 6 {
        if m.ins.x[p] == 0 && ft_key(m, m.ins.b[p]) == kx {
            if m.ins.k[p] == C_GT() { best = 2 }
            if best == 0 && (m.ins.k[p] == C_GE() || m.ins.k[p] == C_EQ()) { best = 1 }
        }
        p = live(m, m.ins.a[p])
        n += 1
    }
    return best
}

// v = a + (b - a) / 2 or more: b when a is not negative and not above b, else -1
fn ft_middle(m: Ir, o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    if op != O_ADD() && op != O_SADDT() { return 0 - 1 }
    mut i = 0
    while i < 2 {
        let a = use_at(m, v, i)
        let half = ft_key(m, use_at(m, v, 1 - i))
        let oh = m.ins.op[half]
        i += 1
        if (oh == O_SHR() || oh == O_SAR() || oh == O_SDIV() || oh == O_UDIV()) && ft_lo(o, a) >= 0 {
            let far = ft_key(m, m.ins.a[half])
            let by = m.ins.b[half]
            if is_constant(m, by) && (m.ins.op[far] == O_SUB() || m.ins.op[far] == O_SSUBT()) {
                let enough = if oh == O_SHR() || oh == O_SAR() { m.ins.x[by] >= 1 && m.ins.x[by] < width(m.ins.ty[v]) } else { m.ins.x[by] >= 2 }
                if enough && ft_key(m, m.ins.b[far]) == ft_key(m, a) { if ft_below(m, o, m.ins.b[far], m.ins.a[far]) > 0 { return live(m, m.ins.a[far]) } }
            }
        }
    }
    return 0 - 1
}

// Has an operand no number at all? Then nobody has come here yet, or never will
fn ft_blank(m: Ir, o: Opt, v: int) -> bool {
    let n = m.ops.shape[m.ins.op[v]]
    if n == 0 || n > 3 { return false }
    if ft_lo(o, m.ins.a[v]) > ft_hi(o, m.ins.a[v]) { return true }
    if n == 1 { return false }
    if ft_lo(o, m.ins.b[v]) > ft_hi(o, m.ins.b[v]) { return true }
    return n == 3 && ft_lo(o, m.ins.c[v]) > ft_hi(o, m.ins.c[v])
}

// ---- the range of one value -----------------------------------------------------------------------
fn ft_eval(m: Ir, mut o: Opt, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    if op == O_CONST() {
        ft_is(o, m.ins.x[v], m.ins.x[v])
    } else if op == O_PHI() {
        ft_phi(m, o, v)
    } else if ft_blank(m, o, v) {
        ft_is(o, MAX64(), MIN64())
    } else if op == O_PI() {
        ft_refine(m, o, v)
    } else if op == O_LOAD() {
        ft_load(m, o, v)
    } else if op == O_ICMP() || op == O_FCMP() {
        ft_is(o, 0, 1)
        if op == O_ICMP() {
            let r = ft_outcome(o, m.ins.k[v] & 255, m.ins.a[v], m.ins.b[v])
            if r >= 0 { ft_is(o, r, r) }
        }
    } else if op == O_SELECT() {
        let b = m.ins.b[v]
        let c = m.ins.c[v]
        ft_is(o, min2(ft_lo(o, b), ft_lo(o, c)), max2(ft_hi(o, b), ft_hi(o, c)))
    } else if op >= O_NEG() && op <= O_TRUNC() {
        ft_unary(m, o, v)
    } else if (op >= O_ADD() && op <= O_UMAX()) || (op >= O_SADDT() && op <= O_UMULT()) {
        ft_binary(m, o, v)
    } else if op == O_VEXT() && m.ins.k[v] < 2 {
        ft_is(o, 0, if m.ins.k[v] == 0 { 255 } else { 65535 })
    } else {
        ft_any(o, ty)
    }
}

fn ft_phi(m: Ir, mut o: Opt, v: int) {
    mut lo = MAX64()
    mut hi = MIN64()
    mut i = 0
    while i < m.ins.b[v] {
        let u = use_at(m, v, i)
        lo = min2(lo, ft_lo(o, u))
        hi = max2(hi, ft_hi(o, u))
        i += 1
    }
    ft_is(o, lo, hi)
}

fn ft_load(m: Ir, mut o: Opt, v: int) {
    let f = m.ins.k[v] & 15
    let ty = m.ins.ty[v]
    if f == M_U8() { ft_is(o, 0, 255) }
    else if f == M_I8() { ft_is(o, 0 - 128, 127) }
    else if f == M_U16() { ft_is(o, 0, 65535) }
    else if f == M_I16() { ft_is(o, 0 - 32768, 32767) }
    else if f == M_U32() && ty == T_I64() { ft_is(o, 0, 4294967295) }
    else if f == M_I32() { ft_any(o, T_I32()) }
    else { ft_any(o, ty) }
}

// a + off cc b: the range of a gets smaller
fn ft_refine(m: Ir, mut o: Opt, v: int) {
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let ty = m.ins.ty[v]
    let off = m.ins.x[v]
    let cc = m.ins.k[v]
    let la = ft_lo(o, a)
    let ha = ft_hi(o, a)
    let lb = ft_lo(o, b)
    let hb = ft_hi(o, b)
    // s = a + off
    mut lo = sum_near(la, off)
    mut hi = sum_near(ha, off)
    if sum_wraps(la, off) || sum_wraps(ha, off) || lo < ft_min(ty) || hi > ft_max(ty) {
        lo = ft_min(ty)
        hi = ft_max(ty)
    }
    if cc == C_EQ() {
        lo = max2(lo, lb)
        hi = min2(hi, hb)
    } else if cc == C_NE() {
        if lb == hb && lo == lb { lo += 1 }
        if lb == hb && hi == lb { hi -= 1 }
    } else if cc == C_LT() || cc == C_LE() {
        hi = min2(hi, if cc == C_LT() { sum_near(hb, 0 - 1) } else { hb })
    } else if cc == C_GT() || cc == C_GE() {
        lo = max2(lo, if cc == C_GT() { sum_near(lb, 1) } else { lb })
    } else if cc == C_ULT() || cc == C_ULE() {
        if lb >= 0 {
            lo = max2(lo, 0)
            hi = min2(hi, if cc == C_ULT() { hb - 1 } else { hb })
        }
    } else if lo >= 0 && lb >= 0 {
        lo = max2(lo, if cc == C_UGT() { sum_near(lb, 1) } else { lb })
    }
    // Back from s to a, unless that crosses the end of the numbers
    if off == MIN64() || sum_wraps(lo, 0 - off) || sum_wraps(hi, 0 - off) || lo - off < ft_min(ty) || hi - off > ft_max(ty) {
        ft_is(o, la, ha)
        return
    }
    ft_is(o, max2(la, lo - off), min2(ha, hi - off))
}

fn ft_unary(m: Ir, mut o: Opt, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let lo = ft_lo(o, a)
    let hi = ft_hi(o, a)
    if op == O_NOT() { ft_is(o, 0 - 1 - hi, 0 - 1 - lo) }
    else if op == O_NEG() { if lo == ft_min(ty) { ft_any(o, ty) } else { ft_is(o, 0 - hi, 0 - lo) } }
    else if op == O_ABS() {
        if lo >= 0 { ft_is(o, lo, hi) }
        else if lo == ft_min(ty) { ft_any(o, ty) }
        else if hi < 0 { ft_is(o, 0 - hi, 0 - lo) }
        else { ft_is(o, 0, max2(hi, 0 - lo)) }
    }
    else if op == O_CLZ() || op == O_CTZ() || op == O_POPCNT() { ft_is(o, 0, width(ty)) }
    else if op == O_SEXT8() { ft_within(o, lo, hi, 0 - 128, 127) }
    else if op == O_SEXT16() { ft_within(o, lo, hi, 0 - 32768, 32767) }
    else if op == O_ZEXT8() { ft_within(o, lo, hi, 0, 255) }
    else if op == O_ZEXT16() { ft_within(o, lo, hi, 0, 65535) }
    else if op == O_SEXT() { ft_is(o, lo, hi) }
    else if op == O_ZEXT() { ft_within(o, lo, hi, 0, 4294967295) }
    else if op == O_TRUNC() { ft_within(o, lo, hi, ft_min(ty), ft_max(ty)) }
    else { ft_any(o, ty) }
}

// The range of the operand when the operation leaves it alone, else that of all results
fn ft_within(mut o: Opt, lo: int, hi: int, least: int, most: int) {
    if lo >= least && hi <= most { ft_is(o, lo, hi) } else { ft_is(o, least, most) }
}

fn ones_up_to(x: int) -> int { return if x <= 0 { 0 } else { low_mask(64 - clz64(x)) } }

fn ft_binary(m: Ir, mut o: Opt, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let la = ft_lo(o, a)
    let ha = ft_hi(o, a)
    let lb = ft_lo(o, b)
    let hb = ft_hi(o, b)
    let both = la >= 0 && lb >= 0
    if op == O_ADD() || op == O_SADDT() {
        ft_result(o, ty, sum_near(la, lb), sum_near(ha, hb), sum_wraps(la, lb) || sum_wraps(ha, hb), op == O_SADDT())
        let top = ft_middle(m, o, v)
        if top >= 0 { ft_is(o, max2(o.ft.nlo, 0), min2(o.ft.nhi, ft_hi(o, top))) }
    } else if op == O_SUB() || op == O_SSUBT() {
        ft_result(o, ty, diff_near(la, hb), diff_near(ha, lb), diff_wraps(la, hb) || diff_wraps(ha, lb), op == O_SSUBT())
        // What is known about the two operands makes the difference positive
        let r = if both { ft_below(m, o, b, a) } else { 0 }
        if r > 0 { ft_is(o, max2(o.ft.nlo, r - 1), min2(o.ft.nhi, ha)) }
    } else if op == O_MUL() || op == O_SMULT() {
        ft_product(o, ty, a, b, op == O_SMULT())
    } else if op == O_UADDT() {
        ft_result(o, ty, sum_near(la, lb), sum_near(ha, hb), !both || sum_wraps(ha, hb), false)
    } else if op == O_USUBT() {
        // It has passed: a is not below b
        if both { ft_is(o, max2(0, la - hb), ha - lb) } else { ft_any(o, ty) }
    } else if op == O_UMULT() {
        if both { ft_product(o, ty, a, b, false) } else { ft_any(o, ty) }
    } else if op >= O_SMIN() && op <= O_UMAX() {
        ft_choice(o, op, ty, a, b)
    } else if op <= O_XOR() {
        ft_bitwise(o, op, ty, la, ha, lb, hb)
    } else if op <= O_ROR() {
        ft_shift(m, o, v)
    } else {
        ft_divide(o, op, ty, a, b)
    }
}

fn ft_choice(mut o: Opt, op: int, ty: int, a: int, b: int) {
    let la = ft_lo(o, a)
    let ha = ft_hi(o, a)
    let lb = ft_lo(o, b)
    let hb = ft_hi(o, b)
    let both = la >= 0 && lb >= 0
    if op == O_SMIN() || (op == O_UMIN() && both) { ft_is(o, min2(la, lb), min2(ha, hb)) }
    else if op == O_SMAX() || (op == O_UMAX() && both) { ft_is(o, max2(la, lb), max2(ha, hb)) }
    else if op == O_UMIN() && (la >= 0 || lb >= 0) { ft_is(o, 0, if la >= 0 { ha } else { hb }) }
    else { ft_any(o, ty) }
}

fn ft_bitwise(mut o: Opt, op: int, ty: int, la: int, ha: int, lb: int, hb: int) {
    let both = la >= 0 && lb >= 0
    if op == O_AND() {
        if both { ft_is(o, 0, min2(ha, hb)) }
        else if la >= 0 || lb >= 0 { ft_is(o, 0, if la >= 0 { ha } else { hb }) }
        else { ft_is(o, ft_min(ty), max2(ha, hb)) }
    } else if both {
        ft_is(o, if op == O_OR() { max2(la, lb) } else { 0 }, ones_up_to(max2(ha, hb)))
    } else if op == O_OR() && (ha < 0 || hb < 0) {
        ft_is(o, ft_min(ty), 0 - 1)
    } else {
        ft_any(o, ty)
    }
}

fn ft_shift(m: Ir, mut o: Opt, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let la = ft_lo(o, a)
    let ha = ft_hi(o, a)
    if !is_constant(m, b) {
        // To the right a number only comes nearer to 0 (or to -1)
        if op == O_SAR() || (op == O_SHR() && la >= 0) { ft_is(o, min2(la, 0), max2(ha, 0 - 1)) } else { ft_any(o, ty) }
        return
    }
    let n = m.ins.x[b] & (width(ty) - 1)
    if op == O_SAR() || (op == O_SHR() && (la >= 0 || n == 0)) { ft_is(o, la >> n, ha >> n) }
    else if op == O_SHR() { ft_is(o, 0, low_mask(width(ty) - n)) }
    else if op == O_SHL() && n < width(ty) - 1 {
        let p = 1 << n
        ft_result(o, ty, mul_near(la, p), mul_near(ha, p), mul_wraps64(la, p) || mul_wraps64(ha, p), false)
    }
    else { ft_any(o, ty) }
}

fn ft_divide(mut o: Opt, op: int, ty: int, a: int, b: int) {
    let la = ft_lo(o, a)
    let ha = ft_hi(o, a)
    let lb = ft_lo(o, b)
    let hb = ft_hi(o, b)
    if op == O_SDIV() && lb >= 1 {
        ft_is(o, la / (if la < 0 { lb } else { hb }), ha / (if ha < 0 { hb } else { lb }))
    } else if op == O_UDIV() && lb >= 1 && (la >= 0 || lb >= 2) {
        ft_is(o, if la >= 0 { la / hb } else { 0 }, if la >= 0 { ha / lb } else { udiv64(low_mask(width(ty)), lb) })
    } else if (op == O_SDIV() || op == O_UDIV()) && la >= 0 && lb >= 0 {
        ft_is(o, 0, ha)
    } else if op == O_SREM() && lb >= 1 {
        ft_is(o, if la < 0 { max2(la, 1 - hb) } else { 0 }, if ha > 0 { min2(ha, hb - 1) } else { 0 })
    } else if op == O_UREM() && lb >= 1 {
        ft_is(o, 0, if la >= 0 { min2(ha, hb - 1) } else { hb - 1 })
    } else if (op == O_SREM() || op == O_UREM()) && la >= 0 && lb >= 0 {
        ft_is(o, 0, ha)
    } else {
        ft_any(o, ty)
    }
}

// Outcome of a comparison as far as the ranges tell: 1, 0 or -1 = not known
fn ft_outcome(o: Opt, cond: int, a: int, b: int) -> int {
    let la = ft_lo(o, a)
    let ha = ft_hi(o, a)
    let lb = ft_lo(o, b)
    let hb = ft_hi(o, b)
    if la > ha || lb > hb { return 0 - 1 }
    mut cc = cond
    if cc >= C_ULT() {
        if (la >= 0 && lb >= 0) || (ha < 0 && hb < 0) {
            cc = if cc == C_ULT() { C_LT() } else if cc == C_ULE() { C_LE() } else if cc == C_UGT() { C_GT() } else { C_GE() }
        } else if la >= 0 && hb < 0 {
            return b2i(cc == C_ULT() || cc == C_ULE())
        } else if ha < 0 && lb >= 0 {
            return b2i(cc == C_UGT() || cc == C_UGE())
        } else {
            return 0 - 1
        }
    }
    if cc == C_EQ() || cc == C_NE() {
        if ha < lb || hb < la { return b2i(cc == C_NE()) }
        if la == ha && lb == hb { return b2i(cc == C_EQ()) }
        return 0 - 1
    }
    if ha < lb { return b2i(cc == C_LT() || cc == C_LE()) }
    if hb < la { return b2i(cc == C_GT() || cc == C_GE()) }
    if ha == lb && (cc == C_LE() || cc == C_GT()) { return b2i(cc == C_LE()) }
    if hb == la && (cc == C_GE() || cc == C_LT()) { return b2i(cc == C_GE()) }
    return 0 - 1
}

// ---- the ranges of all values -----------------------------------------------------------------------
// One walk over the function; true when a range has changed. narrow = only make them smaller
fn ft_round(m: Ir, mut o: Opt, from: int, to: int, round: int, narrow: bool) -> bool {
    mut any = false
    mut i = from
    while i <= to {
        let b = o.g.order.d[i]
        let head = o.g.header.d[b] == b
        mut v = m.blk.first[b]
        while v >= 0 {
            let ty = m.ins.ty[v]
            if ty == T_I32() || ty == T_I64() {
                ft_eval(m, o, v)
                let lo = o.ft.lo.d[v]
                let hi = o.ft.hi.d[v]
                mut l = o.ft.nlo
                mut h = o.ft.nhi
                if narrow {
                    l = max2(l, lo)
                    h = min2(h, hi)
                    if l > h { l = lo ; h = hi }
                } else {
                    l = min2(l, lo)
                    h = max2(h, hi)
                    let wide = (m.ins.op[v] == O_PHI() && (round > 3 || (head && round > 0))) || round > 12
                    if wide && l < lo { l = if l >= 0 { 0 } else if l == 0 - 1 && round < 6 { 0 - 1 } else { ft_min(ty) } }
                    if wide && h > hi { h = ft_max(ty) }
                }
                if l != lo || h != hi {
                    o.ft.lo.d[v] = l
                    o.ft.hi.d[v] = h
                    any = true
                }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    return any
}

fn ft_forget(m: Ir, mut o: Opt, from: int, to: int) {
    mut i = from
    while i <= to {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            o.ft.lo.d[v] = ft_min(m.ins.ty[v])
            o.ft.hi.d[v] = ft_max(m.ins.ty[v])
            v = m.ins.nx[v]
        }
        i += 1
    }
}

fn ft_ranges(m: Ir, mut o: Opt) {
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            // Nothing is known to be reached; what is no integer is never asked for
            let whole = is_int(m.ins.ty[v])
            o.ft.lo.d[v] = if whole { MAX64() } else { MIN64() }
            o.ft.hi.d[v] = if whole { MIN64() } else { MAX64() }
            v = m.ins.nx[v]
        }
        i += 1
    }
    i = 0
    while i < o.g.order.n {
        let end = ft_circle(o, i)
        if end < 0 {
            ft_round(m, o, i, i, 0, false)
            i += 1
        } else {
            ft_settle_circle(m, o, i, end)
            i = end + 1
        }
    }
}

// The last block of the code around block number i that is left only for good, or -1 when no way leads
// back to it: the outermost loop, or loops that share blocks
fn ft_circle(o: Opt, i: int) -> int {
    mut end = 0 - 1
    mut at = i
    while at <= max2(end, i) {
        let b = o.g.order.d[at]
        mut j = 0
        while j < n_preds(o.g, b) {
            end = max2(end, if o.g.num.d[pred_at(o.g, b, j)] >= at { o.g.num.d[pred_at(o.g, b, j)] } else { 0 - 1 })
            j += 1
        }
        at += 1
    }
    return end
}

fn ft_settle_circle(m: Ir, mut o: Opt, from: int, to: int) {
    mut round = 0
    while ft_round(m, o, from, to, round, false) {
        round += 1
        if round > 40 {
            // Never seen; the whole range of the type is always right
            ft_forget(m, o, from, to)
            return
        }
    }
    ft_round(m, o, from, to, 0, true)
    ft_round(m, o, from, to, 1, true)
}

// ---- proofs: v <= u + c ----------------------------------------------------------------------------------
// All numbers are signed and exact here. A definition is followed on the side of v (what is above v) or of
// u (what is below u). The two values belong to the same moment: one of them stands above the other in the
// dominator tree, and a phi is only entered when the other value stands strictly above its block, so the
// value on an edge is compared with the same u. Coming back to a claim about a phi that is being
// proved is induction over the rounds; it holds when the claim has not become stronger on the way.

// Is the result of v exact, not taken modulo 2^width?
fn ft_exact(m: Ir, o: Opt, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_SADDT() || op == O_SSUBT() || op == O_SMULT() { return true }
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let la = ft_lo(o, a)
    let ha = ft_hi(o, a)
    if op == O_ADD() || op == O_UADDT() {
        if !sum_wraps(la, ft_lo(o, b)) && !sum_wraps(ha, ft_hi(o, b)) { if la + ft_lo(o, b) >= ft_min(ty) && ha + ft_hi(o, b) <= ft_max(ty) { return true } }
        return ft_middle(m, o, v) >= 0
    }
    if op == O_SUB() || op == O_USUBT() {
        if diff_wraps(la, ft_hi(o, b)) || diff_wraps(ha, ft_lo(o, b)) { return false }
        return la - ft_hi(o, b) >= ft_min(ty) && ha - ft_lo(o, b) <= ft_max(ty)
    }
    if op == O_MUL() && is_constant(m, b) {
        let k = m.ins.x[b]
        if k <= 0 || mul_wraps64(la, k) || mul_wraps64(ha, k) { return false }
        return la * k >= ft_min(ty) && ha * k <= ft_max(ty)
    }
    if op == O_SHL() && is_constant(m, b) {
        let n = m.ins.x[b] & (width(ty) - 1)
        return n < width(ty) - 1 && la >= 0 && ha <= ft_max(ty) >> n
    }
    return false
}

// Is the greatest value of v known, and has it an opposite? The least number of all has none
fn ft_top(o: Opt, v: int) -> bool { return ft_hi(o, v) < MAX64() && ft_hi(o, v) > MIN64() }

fn prove(m: Ir, mut o: Opt, left: int, right: int, c: int) -> bool {
    // A bound at the end of the numbers may have been clipped there
    if o.ft.steps <= 0 || c == MIN64() { return false }
    o.ft.steps -= 1
    let v = live(m, left)
    let u = live(m, right)
    if ft_lo(o, v) > ft_hi(o, v) || ft_lo(o, u) > ft_hi(o, u) { return false }
    if sum_wraps(ft_lo(o, u), c) { if c > 0 { return true } } else if ft_hi(o, v) <= ft_lo(o, u) + c { return true }
    if ft_key(m, v) == ft_key(m, u) { return c >= 0 }
    if pv_above(m, o, v, u, c) { return true }
    return pv_below(m, o, v, u, c)
}

fn pv_either(m: Ir, mut o: Opt, a: int, b: int, u: int, c: int) -> bool {
    if prove(m, o, a, u, c) { return true }
    return prove(m, o, b, u, c)
}

// Something that is not below v
fn pv_above(m: Ir, mut o: Opt, v: int, u: int, c: int) -> bool {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op == O_PI() {
        let cc = m.ins.k[v]
        let strict = cc == C_LT() || cc == C_ULT()
        if strict || cc == C_LE() || cc == C_EQ() || cc == C_ULE() {
            // a + off is not above b, one less when strict; it must not have wrapped
            if (cc < C_ULT() || ft_lo(o, b) >= 0) && pi_exact(m, o, v) { if prove(m, o, b, u, sum_near(sum_near(c, m.ins.x[v]), b2i(strict))) { return true } }
        }
        return prove(m, o, a, u, c)
    }
    if op == O_PHI() { return pv_phi(m, o, v, u, c, true) }
    if op == O_ADD() || op == O_SADDT() || op == O_UADDT() {
        let top = ft_middle(m, o, v)
        if top >= 0 { if prove(m, o, top, u, sum_near(c, b2i(pv_strict_middle(m, o, v)))) { return true } }
        if !ft_exact(m, o, v) { return false }
        if ft_top(o, b) { if prove(m, o, a, u, sum_near(c, 0 - ft_hi(o, b))) { return true } }
        return ft_top(o, a) && prove(m, o, b, u, sum_near(c, 0 - ft_hi(o, a)))
    }
    if op == O_SUB() || op == O_SSUBT() || op == O_USUBT() {
        return ft_lo(o, b) > MIN64() && ft_exact(m, o, v) && prove(m, o, a, u, sum_near(c, ft_lo(o, b)))
    }
    if op == O_SMIN() { return pv_either(m, o, a, b, u, c) }
    if op == O_SMAX() { return prove(m, o, a, u, c) && prove(m, o, b, u, c) }
    if op == O_SELECT() { return prove(m, o, b, u, c) && prove(m, o, m.ins.c[v], u, c) }
    if op == O_AND() {
        if ft_lo(o, a) >= 0 { if prove(m, o, a, u, c) { return true } }
        return ft_lo(o, b) >= 0 && prove(m, o, b, u, c)
    }
    if op == O_UREM() || op == O_SREM() {
        if ft_lo(o, b) >= 1 { if prove(m, o, b, u, sum_near(c, 1)) { return true } }
        return ft_lo(o, a) >= 0 && ft_lo(o, b) >= 0 && prove(m, o, a, u, c)
    }
    if op == O_SHR() || op == O_SAR() || op == O_UDIV() || op == O_SDIV() { return ft_lo(o, a) >= 0 && ft_lo(o, b) >= 0 && prove(m, o, a, u, c) }
    return pv_same(m, o, v) && prove(m, o, a, u, c)
}

// Conversions that keep the number
fn pv_same(m: Ir, o: Opt, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_SEXT() { return true }
    if op == O_ZEXT() { return ft_lo(o, m.ins.a[v]) >= 0 }
    if op == O_TRUNC() { return ft_lo(o, m.ins.a[v]) >= 0 - 2147483648 && ft_hi(o, m.ins.a[v]) <= 2147483647 }
    return false
}

fn pi_exact(m: Ir, o: Opt, v: int) -> bool {
    let off = m.ins.x[v]
    let ty = m.ins.ty[v]
    let lo = ft_lo(o, m.ins.a[v])
    let hi = ft_hi(o, m.ins.a[v])
    if off == 0 { return true }
    return !sum_wraps(lo, off) && !sum_wraps(hi, off) && lo + off >= ft_min(ty) && hi + off <= ft_max(ty)
}

// v = a + (b - a) / 2 stays below b when a does
fn pv_strict_middle(m: Ir, o: Opt, v: int) -> bool {
    mut i = 0
    while i < 2 {
        let half = ft_key(m, use_at(m, v, i))
        if m.ins.op[half] >= O_SHR() && m.ins.op[half] <= O_UDIV() {
            let far = ft_key(m, m.ins.a[half])
            if m.ins.op[far] == O_SUB() || m.ins.op[far] == O_SSUBT() { return ft_below(m, o, m.ins.b[far], m.ins.a[far]) == 2 }
        }
        i += 1
    }
    return false
}

// Something that is not above u
fn pv_below(m: Ir, mut o: Opt, v: int, u: int, c: int) -> bool {
    let op = m.ins.op[u]
    let a = m.ins.a[u]
    let b = m.ins.b[u]
    if op == O_PI() {
        let cc = m.ins.k[u]
        if cc == C_GT() || cc == C_GE() || cc == C_EQ() {
            if pi_exact(m, o, u) && m.ins.x[u] > MIN64() { if prove(m, o, v, b, sum_near(sum_near(c, 0 - m.ins.x[u]), b2i(cc == C_GT()))) { return true } }
        }
        return prove(m, o, v, a, c)
    }
    if op == O_PHI() { return pv_phi(m, o, u, v, c, false) }
    if op == O_ADD() || op == O_SADDT() || op == O_UADDT() {
        if !ft_exact(m, o, u) { return false }
        if ft_lo(o, b) > MIN64() { if prove(m, o, v, a, sum_near(c, ft_lo(o, b))) { return true } }
        return ft_lo(o, a) > MIN64() && prove(m, o, v, b, sum_near(c, ft_lo(o, a)))
    }
    if op == O_SUB() || op == O_SSUBT() || op == O_USUBT() {
        return ft_top(o, b) && ft_exact(m, o, u) && prove(m, o, v, a, sum_near(c, 0 - ft_hi(o, b)))
    }
    if op == O_SMAX() {
        if prove(m, o, v, a, c) { return true }
        return prove(m, o, v, b, c)
    }
    if op == O_SMIN() { return prove(m, o, v, a, c) && prove(m, o, v, b, c) }
    if op == O_SELECT() { return prove(m, o, v, b, c) && prove(m, o, v, m.ins.c[u], c) }
    if op == O_OR() || op == O_SHL() {
        if ft_lo(o, a) < 0 || (op == O_SHL() && !ft_exact(m, o, u)) { return false }
        if op == O_OR() && ft_lo(o, b) < 0 { return false }
        if prove(m, o, v, a, c) { return true }
        return op == O_OR() && prove(m, o, v, b, c)
    }
    return pv_same(m, o, u) && prove(m, o, v, a, c)
}

// w itself, or the value it is a name of, defined strictly above block b; -1 when there is none
fn pv_reach(m: Ir, o: Opt, w: int, b: int) -> int {
    mut p = w
    while m.ins.blk[p] == b || !dominates(o.g, m.ins.blk[p], b) {
        if m.ins.op[p] != O_PI() { return 0 - 1 }
        p = live(m, m.ins.a[p])
    }
    return p
}

// p is a phi; top: p <= other + c, else other <= p + c. All edges have to agree
fn pv_phi(m: Ir, mut o: Opt, p: int, other: int, c: int, top: bool) -> bool {
    let b = m.ins.blk[p]
    mut i = 0
    let key = ft_key(m, other)
    let twin = m.ins.op[key] == O_PHI() && m.ins.blk[key] == b
    let still = if twin { key } else { pv_reach(m, o, other, b) }
    if still < 0 { return false }
    let v = if top { p } else { still }
    let u = if top { still } else { p }
    while i < o.ft.av.n {
        if ft_key(m, o.ft.av.d[i]) == ft_key(m, v) && ft_key(m, o.ft.au.d[i]) == ft_key(m, u) { return c >= o.ft.ac.d[i] }
        i += 1
    }
    if o.ft.av.n >= 6 { return false }
    ints_push(o.ft.av, v)
    ints_push(o.ft.au, u)
    ints_push(o.ft.ac, c)
    mut good = true
    i = 0
    while i < m.ins.b[p] && good {
        // Pair i of every phi belongs to the same edge
        let x = use_at(m, p, i)
        let y = if twin { use_at(m, still, i) } else { still }
        good = if top { prove(m, o, x, y, c) } else { prove(m, o, y, x, c) }
        i += 1
    }
    ints_pop(o.ft.av)
    ints_pop(o.ft.au)
    ints_pop(o.ft.ac)
    return good
}

// A new question
fn ft_ask(m: Ir, mut o: Opt, v: int, u: int, c: int) -> bool {
    o.ft.steps = 60
    o.ft.av.n = 0
    o.ft.au.n = 0
    o.ft.ac.n = 0
    return prove(m, o, v, u, c)
}

// ---- what follows ---------------------------------------------------------------------------------------------
// Outcome of a comparison: 1, 0 or -1 = not known
// The number that v multiplies its first operand with, 0 = v is no such product
fn ft_times(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if m.ins.ty[v] != T_I64() { return 0 }
    if op == O_ADD() || op == O_SADDT() { return if live(m, m.ins.a[v]) == live(m, m.ins.b[v]) { 2 } else { 0 } }
    if op != O_MUL() && op != O_SHL() { return 0 }
    if !is_constant(m, m.ins.b[v]) { return 0 }
    let c = m.ins.x[m.ins.b[v]]
    if op == O_MUL() { return c }
    return if c >= 0 && c < 32 { 1 << c } else { 0 }
}

// Never negative: known as a range, or it begins that high and only grows, and what is known about its greatest value leaves room for a step
fn ft_from_zero(m: Ir, o: Opt, i: int) -> bool {
    if ft_lo(o, i) > ft_hi(o, i) { return false }
    if ft_lo(o, i) >= 0 { return true }
    let f = ft_key(m, i)
    if m.ins.op[f] != O_PHI() || m.ins.ty[f] != T_I64() { return false }
    for j in irange(0, m.ins.b[f]) {
        let x = use_at(m, f, j)
        if ft_lo(o, live(m, x)) < 0 {
            let s = ft_key(m, live(m, x))
            if m.ins.op[s] != O_ADD() && m.ins.op[s] != O_SADDT() { return false }
            if !is_constant(m, m.ins.b[s]) || ft_key(m, live(m, m.ins.a[s])) != f { return false }
            if m.ins.x[m.ins.b[s]] < 0 || sum_wraps(ft_hi(o, f), m.ins.x[m.ins.b[s]]) { return false }
        }
    }
    return true
}

// 0 <= v <= u + c for v = i * k + e, where i counts the parts of k things in u: i is below a number q with q * k <= u, so v is at most u - k + e.
// Neither the product nor the sum can leave the numbers then, whatever is known about their ranges
fn ft_parts(m: Ir, mut o: Opt, v: int, u: int, c: int) -> bool {
    mut p = live(m, v)
    mut e = 0
    if m.ins.op[p] == O_ADD() && is_constant(m, m.ins.b[p]) {
        e = m.ins.x[m.ins.b[p]]
        p = live(m, m.ins.a[p])
    }
    let k = ft_times(m, p)
    if k < 2 || k > 1 << 31 || e < 0 || e > k || e - k > c { return false }
    let i = live(m, m.ins.a[p])
    if !ft_from_zero(m, o, i) { return false }
    // The length may say itself how many parts it has
    let y = ft_key(m, live(m, u))
    if ft_times(m, y) >= k {
        let q = live(m, m.ins.a[y])
        if ft_quotient(m, o, q, k, u, 0) { if ft_ask(m, o, i, q, 0 - 1) { return true } }
    }
    // What i is compared with: itself, or what comes back into the loop
    if ft_parts_below(m, o, i, i, k, u) { return true }
    if m.ins.op[ft_key(m, i)] != O_PHI() { return false }
    let f = ft_key(m, i)
    for j in irange(0, m.ins.b[f]) { if ft_parts_below(m, o, live(m, use_at(m, f, j)), i, k, u) { return true } }
    return false
}

fn ft_parts_below(m: Ir, mut o: Opt, from: int, i: int, k: int, u: int) -> bool {
    mut w = from
    mut n = 0
    while m.ins.op[w] == O_PI() && n < 8 {
        let q = live(m, m.ins.b[w])
        if ft_quotient(m, o, q, k, u, 0) { if ft_ask(m, o, i, q, 0 - 1) { return true } }
        w = live(m, m.ins.a[w])
        n += 1
    }
    // x & (q - 1), the place in a table with q rows
    if m.ins.op[w] != O_AND() { return false }
    for side in irange(0, 2) {
        let b = ft_key(m, use_at(m, w, side))
        if m.ins.op[b] == O_ADD() && is_constant(m, m.ins.b[b]) {
            let q = live(m, m.ins.a[b])
            if m.ins.x[m.ins.b[b]] < 0 && ft_quotient(m, o, q, k, u, 0) { if ft_ask(m, o, i, q, 0 - 1) { return true } }
        }
    }
    return false
}

// q <= p, also for quotients by the same number: a / d <= b / d when a <= b
fn ft_fewer(m: Ir, mut o: Opt, q: int, p: int) -> bool {
    if ft_ask(m, o, q, p, 0) { return true }
    let x = ft_key(m, live(m, q))
    let y = ft_key(m, live(m, p))
    let op = m.ins.op[x]
    if (op != O_UDIV() && op != O_SDIV()) || (m.ins.op[y] != O_UDIV() && m.ins.op[y] != O_SDIV()) { return false }
    if !is_constant(m, m.ins.b[x]) || live(m, m.ins.b[x]) != live(m, m.ins.b[y]) { return false }
    let a = live(m, m.ins.a[x])
    let b = live(m, m.ins.a[y])
    return m.ins.x[m.ins.b[x]] > 0 && ft_lo(o, a) >= 0 && ft_lo(o, b) >= 0 && ft_ask(m, o, a, b, 0)
}

// Is q * k <= u, without leaving the numbers?
fn ft_quotient(m: Ir, mut o: Opt, q: int, k: int, u: int, depth: int) -> bool {
    let x = ft_key(m, live(m, q))
    let y = ft_key(m, live(m, u))
    // What is known about u here may be more than what is known where it was made
    let least = max2(ft_lo(o, y), ft_lo(o, live(m, u)))
    if least < 0 || ft_lo(o, y) > ft_hi(o, y) { return false }
    if is_constant(m, x) { return m.ins.x[x] <= least / k }
    let op = m.ins.op[x]
    // u is a number of parts itself, k or more of each: then there have to be as many of them as q
    if ft_times(m, y) >= k && depth < 2 {
        let parts = live(m, m.ins.a[y])
        if ft_lo(o, parts) >= 0 && ft_exact(m, o, y) { if ft_fewer(m, o, x, parts) { return true } }
    }
    let halves = op == O_SHR() || op == O_SAR()
    if op == O_UDIV() || op == O_SDIV() || halves {
        if !is_constant(m, m.ins.b[x]) { return false }
        let d = m.ins.x[m.ins.b[x]]
        if halves && (d < 0 || d > 40) { return false }
        return (if halves { 1 << d } else { d }) >= k && ft_key(m, live(m, m.ins.a[x])) == y
    }
    if op != O_PHI() || m.ins.op[y] != O_PHI() || depth > 2 { return false }
    if m.ins.blk[x] != m.ins.blk[y] { return false }
    for j in irange(0, m.ins.b[x]) { if !ft_quotient(m, o, use_at(m, x, j), k, use_at(m, y, j), depth + 1) { return false } }
    return true
}

// 0 <= v < u for v = low + half in a search that makes a part of u smaller: low and size are phis of one loop, half = size >> k,
// size is at least 1 here, and every way back brings (low or low + half, size - half). Then 0 <= low, 0 <= size and low + size <= u hold
// by induction, and no sum or difference among them can leave the numbers, whatever their operations check
fn ft_window(m: Ir, mut o: Opt, v: int, u: int) -> bool {
    let x = ft_key(m, live(m, v))
    if (m.ins.op[x] != O_ADD() && m.ins.op[x] != O_SADDT()) || m.ins.ty[x] != T_I64() { return false }
    let a = ft_key(m, live(m, m.ins.a[x]))
    let b = ft_key(m, live(m, m.ins.b[x]))
    return ft_window_of(m, o, a, b, u) || ft_window_of(m, o, b, a, u)
}

fn ft_window_of(m: Ir, mut o: Opt, low: int, half: int, u: int) -> bool {
    if m.ins.op[low] != O_PHI() || (m.ins.op[half] != O_SHR() && m.ins.op[half] != O_SAR()) || !is_constant(m, m.ins.b[half]) { return false }
    let k = m.ins.x[m.ins.b[half]]
    let now = live(m, m.ins.a[half])
    let size = ft_key(m, now)
    if k < 1 || k > 63 || m.ins.op[size] != O_PHI() || size == low || m.ins.blk[size] != m.ins.blk[low] { return false }
    if ft_lo(o, now) < 1 || ft_lo(o, now) > ft_hi(o, now) { return false }
    let all = pv_reach(m, o, live(m, u), m.ins.blk[low])
    if all < 0 { return false }
    for j in irange(0, m.ins.b[low]) {
        let x = live(m, use_at(m, low, j))
        let y = live(m, use_at(m, size, j))
        if !ft_window_step(m, x, y, low, half, size) {
            // The way in
            if !is_constant(m, ft_key(m, x)) || ft_lo(o, y) < 0 || ft_lo(o, y) > ft_hi(o, y) { return false }
            let from = m.ins.x[ft_key(m, x)]
            if from < 0 || !ft_ask(m, o, y, all, 0 - from) { return false }
        }
    }
    return true
}

fn ft_window_step(m: Ir, x: int, y: int, low: int, half: int, size: int) -> bool {
    let less = ft_key(m, y)
    if m.ins.op[less] != O_SUB() && m.ins.op[less] != O_SSUBT() { return false }
    if ft_key(m, live(m, m.ins.a[less])) != size || ft_key(m, live(m, m.ins.b[less])) != half { return false }
    return ft_window_low(m, x, low, half, 0)
}

// Is x either low or low + half, whichever way was taken?
fn ft_window_low(m: Ir, x: int, low: int, half: int, depth: int) -> bool {
    let w = ft_key(m, x)
    if w == low { return true }
    let op = m.ins.op[w]
    if depth > 3 { return false }
    if op == O_SELECT() { return ft_window_low(m, live(m, m.ins.b[w]), low, half, depth + 1) && ft_window_low(m, live(m, m.ins.c[w]), low, half, depth + 1) }
    if op == O_PHI() {
        for j in irange(0, m.ins.b[w]) { if !ft_window_low(m, live(m, use_at(m, w, j)), low, half, depth + 1) { return false } }
        return true
    }
    if op != O_ADD() && op != O_SADDT() { return false }
    let a = ft_key(m, live(m, m.ins.a[w]))
    let b = ft_key(m, live(m, m.ins.b[w]))
    return (a == low && b == half) || (a == half && b == low)
}

fn ft_decide(m: Ir, mut o: Opt, cond: int, a: int, b: int) -> int {
    let r = ft_outcome(o, cond, a, b)
    if r >= 0 || is_constant(m, a) || is_constant(m, b) { return r }
    mut cc = cond
    if cc == C_ULT() || cc == C_ULE() { if ft_parts(m, o, a, b, 0 - b2i(cc == C_ULT())) { return 1 } }
    if cc >= C_ULT() {
        if ft_lo(o, a) < 0 || ft_lo(o, b) < 0 { return 0 - 1 }
        cc = if cc == C_ULT() { C_LT() } else if cc == C_ULE() { C_LE() } else if cc == C_UGT() { C_GT() } else { C_GE() }
    }
    if cc == C_GT() || cc == C_GE() { return ft_decide(m, o, cond_swap(cc), b, a) }
    if cc == C_LT() {
        if ft_ask(m, o, a, b, 0 - 1) || ft_parts(m, o, a, b, 0 - 1) { return 1 }
        if ft_ask(m, o, b, a, 0) { return 0 }
    } else if cc == C_LE() {
        if ft_ask(m, o, a, b, 0) || ft_parts(m, o, a, b, 0) { return 1 }
        if ft_ask(m, o, b, a, 0 - 1) { return 0 }
    } else if ft_ask(m, o, a, b, 0 - 1) || ft_ask(m, o, b, a, 0 - 1) {
        return b2i(cc == C_NE())
    }
    return 0 - 1
}

// v has the value of w from now on
fn ft_becomes(mut m: Ir, mut o: Opt, v: int, w: int) {
    known_early(o, m, v)
    ins_remove(m, v)
    m.ins.fwd[v] = w
    o.changed += 1
}

fn ft_number(mut m: Ir, mut o: Opt, v: int, x: int) { ft_becomes(m, o, v, ft_const(m, o, m.ins.ty[v], x)) }

fn ft_turn(mut m: Ir, mut o: Opt, v: int, op: int) {
    known_early(o, m, v)
    m.ins.op[v] = op
    m.ins.x[v] = 0
    o.changed += 1
}

// The index of v was proved to be a number of parts below the length, so the sum i + i it is made of stays inside the numbers as well. The facts
// have to hold where the sum stands: it is in the same block, and what is known about the length was known where the length was made
fn ft_product_fits(mut m: Ir, mut o: Opt, v: int) {
    mut p = live(m, m.ins.a[v])
    if m.ins.op[p] == O_ADD() && is_constant(m, m.ins.b[p]) { p = live(m, m.ins.a[p]) }
    if m.ins.op[p] != O_SADDT() || m.ins.blk[p] != m.ins.blk[v] || ft_lo(o, ft_key(m, m.ins.b[v])) < 0 { return }
    if ft_times(m, p) == 2 && ft_parts(m, o, m.ins.a[v], ft_key(m, m.ins.b[v]), 0 - 1) { ft_turn(m, o, p, O_ADD()) }
}

fn ft_improve(mut m: Ir, mut o: Opt, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let lo = o.ft.lo.d[v]
    let hi = o.ft.hi.d[v]
    if op == O_CHKIDX() {
        let i = m.ins.a[v]
        if ft_lo(o, i) >= 0 {
            if ft_ask(m, o, i, m.ins.b[v], 0 - 1) {
                ins_remove(m, v)
                o.changed += 1
                return
            }
        }
        if ft_window(m, o, i, m.ins.b[v]) || ft_parts(m, o, i, m.ins.b[v], 0 - 1) {
            ft_product_fits(m, o, v)
            ins_remove(m, v)
            o.changed += 1
        }
        return
    }
    if (ty != T_I32() && ty != T_I64()) || op == O_CONST() || op == O_PI() { return }
    if op >= O_SADDT() && op <= O_UMULT() { ft_checked(m, o, v) }
    if lo == hi && removable(m, v) {
        ft_number(m, o, v, lo)
        return
    }
    if op == O_ICMP() {
        let r = ft_decide(m, o, m.ins.k[v] & 255, m.ins.a[v], m.ins.b[v])
        if r >= 0 { ft_number(m, o, v, r) }
        return
    }
    if op == O_PHI() || op == O_SELECT() { return }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op >= O_SMIN() && op <= O_UMAX() {
        let r = ft_decide(m, o, if op <= O_SMAX() { C_LE() } else { C_ULE() }, a, b)
        if r >= 0 { ft_becomes(m, o, v, if (r == 1) == (op == O_SMIN() || op == O_UMIN()) { a } else { b }) }
    } else if op >= O_SDIV() && op <= O_UREM() {
        ft_division(m, o, v)
    } else if op == O_AND() && is_constant(m, b) {
        // All bits that a can have are kept
        let ones = ones_up_to(ft_hi(o, a))
        if ft_lo(o, a) >= 0 && (m.ins.x[b] & ones) == ones { ft_becomes(m, o, v, a) }
    } else if op == O_SAR() && ft_lo(o, a) >= 0 {
        ft_turn(m, o, v, O_SHR())
    } else if op == O_ABS() && ft_lo(o, a) >= 0 {
        ft_becomes(m, o, v, a)
    } else if op == O_ABS() && ft_hi(o, a) <= 0 {
        ft_turn(m, o, v, O_NEG())
    } else if op == O_SEXT() || op == O_ZEXT() {
        ft_widen(m, o, v)
    } else if op >= O_SEXT8() && op <= O_ZEXT16() {
        let most = if op == O_SEXT8() { 127 } else if op == O_SEXT16() { 32767 } else if op == O_ZEXT8() { 255 } else { 65535 }
        let least = if op <= O_SEXT16() { 0 - most - 1 } else { 0 }
        if ft_lo(o, a) >= least && ft_hi(o, a) <= most { ft_becomes(m, o, v, a) }
    }
}

// Extensions: of a number that was cut without loss, of one that is never negative
fn ft_widen(mut m: Ir, mut o: Opt, v: int) {
    let a = m.ins.a[v]
    let cut = ft_key(m, a)
    if m.ins.op[cut] == O_TRUNC() {
        let x = m.ins.a[cut]
        let signed = m.ins.op[v] == O_SEXT()
        if ft_lo(o, x) >= (if signed { 0 - 2147483648 } else { 0 }) && ft_hi(o, x) <= (if signed { 2147483647 } else { 4294967295 }) {
            ft_becomes(m, o, v, x)
            return
        }
    }
    if is_opc(m, cut, O_ADD()) && m.ins.ty[v] == T_I64() { if ft_widen_sum(m, o, v, cut) { return } }
    if m.ins.op[v] == O_SEXT() && ft_lo(o, a) >= 0 { ft_turn(m, o, v, O_ZEXT()) }
}

// x + number that stays in 32 bits: the number goes outside, where it is a part of an address
fn ft_widen_sum(mut m: Ir, mut o: Opt, v: int, sum: int) -> bool {
    let x = m.ins.a[sum]
    let by = right_num(m, sum)
    let lo = ft_lo(o, x)
    let hi = ft_hi(o, x)
    if lo > hi { return false }
    let least = if m.ins.op[v] == O_SEXT() { 0 - 2147483648 } else { 0 }
    if lo < least || lo + by < least || hi + by > 2147483647 { return false }
    let wide = put_in(m, v, if lo >= 0 { O_ZEXT() } else { O_SEXT() }, T_I64(), x, 0 - 1, 0, 0)
    ft_room(o, m)
    known_early(o, m, v)
    o.ft.lo.d[wide] = lo
    o.ft.hi.d[wide] = hi
    m.ins.op[v] = O_ADD()
    m.ins.a[v] = wide
    let right = ft_const(m, o, T_I64(), by)
    m.ins.b[v] = right
    o.changed += 1
    return true
}

// A checked operation that cannot fail
fn ft_checked(mut m: Ir, mut o: Opt, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let la = ft_lo(o, a)
    let ha = ft_hi(o, a)
    let lb = ft_lo(o, b)
    let hb = ft_hi(o, b)
    let both = la >= 0 && lb >= 0
    if la > ha || lb > hb { return }
    mut fits = false
    if op == O_SADDT() {
        fits = (!sum_wraps(la, lb) && !sum_wraps(ha, hb) && la + lb >= ft_min(ty) && ha + hb <= ft_max(ty)) || ft_middle(m, o, v) >= 0
    } else if op == O_SSUBT() {
        fits = !diff_wraps(la, hb) && !diff_wraps(ha, lb) && la - hb >= ft_min(ty) && ha - lb <= ft_max(ty)
    } else if op == O_UADDT() {
        fits = both
    } else if op == O_USUBT() {
        if both { fits = ft_ask(m, o, b, a, 0) }
    } else if op == O_SMULT() || both {
        // Products that are numbers of the signed type fit into the unsigned one as well
        let p = mul_near(la, lb)
        let q = mul_near(la, hb)
        let r = mul_near(ha, lb)
        let s = mul_near(ha, hb)
        let wraps = mul_wraps64(la, lb) || mul_wraps64(la, hb) || mul_wraps64(ha, lb) || mul_wraps64(ha, hb)
        fits = !wraps && min2(min2(p, q), min2(r, s)) >= ft_min(ty) && max2(max2(p, q), max2(r, s)) <= ft_max(ty)
    }
    if fits { ft_turn(m, o, v, if op == O_SADDT() || op == O_UADDT() { O_ADD() } else if op == O_SSUBT() || op == O_USUBT() { O_SUB() } else { O_MUL() }) }
}

fn ft_division(mut m: Ir, mut o: Opt, v: int) {
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let op = m.ins.op[v]
    if ft_lo(o, a) < 0 || ft_lo(o, b) < 0 { return }
    if !is_constant(m, b) { if ft_ask(m, o, a, b, 0 - 1) { if op == O_SDIV() || op == O_UDIV() { ft_number(m, o, v, 0) } else { ft_becomes(m, o, v, a) } ; return } }
    if op == O_SDIV() { ft_turn(m, o, v, O_UDIV()) }
    if op == O_SREM() { ft_turn(m, o, v, O_UREM()) }
}

// ---- the largest index first -----------------------------------------------------------------------------------
// a[i], a[i + 1], a[i + 2] in one block: when the first check looks at i + 2, the others follow from it.
// Checks may move among each other and over memory, but not over calls that do something.
fn ft_group(mut m: Ir, mut o: Opt, b: int) {
    mut v = m.blk.first[b]
    while v >= 0 {
        if m.ins.op[v] == O_CHKIDX() { ft_group_from(m, o, v) }
        v = m.ins.nx[v]
    }
}

// An index as base + number; the base of a constant is -1
fn ft_index_base(m: Ir, i: int) -> int {
    let k = ft_key(m, i)
    if is_constant(m, k) { return 0 - 1 }
    if is_opc(m, k, O_ADD()) { return ft_key(m, m.ins.a[k]) }
    return k
}
fn ft_index_at(m: Ir, i: int) -> int {
    let k = ft_key(m, i)
    if is_constant(m, k) { return m.ins.x[k] }
    if is_opc(m, k, O_ADD()) { return right_num(m, k) }
    return 0
}

// May a check move from behind w to the front of it?
fn ft_passes(m: Ir, w: int) -> bool {
    let op = m.ins.op[w]
    if op_is_call(op) { return (call_attr(m, w) & 3) != 0 }
    return op != O_CHKQC() && !(op >= O_ALOAD() && op <= O_FENCE())
}

fn ft_group_from(mut m: Ir, mut o: Opt, v: int) {
    let i = m.ins.a[v]
    let n = ft_key(m, m.ins.b[v])
    // Larger by less than 4096: the sum must not wrap
    if ft_lo(o, i) < 0 || ft_hi(o, i) > MAX64() - 4096 { return }
    let base = ft_index_base(m, i)
    let start = ft_index_at(m, i)
    mut most = start
    mut best = 0 - 1
    mut w = m.ins.nx[v]
    mut left = 200
    while w >= 0 && left > 0 && ft_passes(m, w) {
        if m.ins.op[w] == O_CHKIDX() {
            if ft_key(m, m.ins.b[w]) == n && ft_index_base(m, m.ins.a[w]) == base {
                let at = ft_index_at(m, m.ins.a[w])
                if at > most && at - start < 4096 {
                    most = at
                    best = w
                }
            }
        }
        left -= 1
        w = m.ins.nx[w]
    }
    if best < 0 { return }
    let far = if base < 0 { ft_const(m, o, T_I64(), most) } else { put_in(m, v, O_ADD(), T_I64(), i, ft_const(m, o, T_I64(), most - start), 0, 0) }
    ft_room(o, m)
    m.ins.a[v] = far
    m.ins.x[v] = m.ins.x[best]
    m.ins.pos[v] = m.ins.pos[best]
    // The names behind the check know more now
    w = m.ins.nx[v]
    while m.ins.op[w] == O_PI() {
        if m.ins.k[w] == C_LT() && m.ins.x[w] == 0 && ft_key(m, w) == ft_key(m, i) { m.ins.x[w] = most - start }
        if m.ins.k[w] == C_GT() && ft_key(m, w) == n { m.ins.b[w] = far }
        w = m.ins.nx[w]
    }
    o.changed += 1
}

// ---- the pass ------------------------------------------------------------------------------------------------------
fn ft_end(mut m: Ir, mut o: Opt) {
    mut i = 0
    while i < o.ft.pis.n {
        let p = o.ft.pis.d[i]
        if m.ins.blk[p] >= 0 { ins_remove(m, p) }
        m.ins.fwd[p] = m.ins.a[p]
        i += 1
    }
    settle_all(m, o)
}

// The range once more: operands may know more than when it was found
fn ft_sharpen(m: Ir, mut o: Opt, v: int) {
    let ty = m.ins.ty[v]
    if ty != T_I32() && ty != T_I64() { return }
    ft_eval(m, o, v)
    let lo = max2(o.ft.lo.d[v], o.ft.nlo)
    let hi = min2(o.ft.hi.d[v], o.ft.nhi)
    // A row made after the ranges starts empty, a contradiction means that nobody gets here
    if o.ft.lo.d[v] > o.ft.hi.d[v] {
        o.ft.lo.d[v] = o.ft.nlo
        o.ft.hi.d[v] = o.ft.nhi
    } else if lo <= hi {
        o.ft.lo.d[v] = lo
        o.ft.hi.d[v] = hi
    }
}

// Uses what is known about integers in function f; o.g is up to date, phis in the order of predecessors
fn facts(mut m: Ir, mut o: Opt) -> bool {
    let before = o.changed
    op_set_shape(m, O_PI(), 2)
    opt_room(o, m)
    ft_room(o, m)
    ft_names(m, o)
    ft_ranges(m, o)
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        ft_group(m, o, b)
        mut v = m.blk.first[b]
        while v >= 0 {
            let next = m.ins.nx[v]
            settle(m, o, v)
            ft_sharpen(m, o, v)
            ft_improve(m, o, v)
            v = next
        }
        i += 1
    }
    ft_end(m, o)
    return o.changed != before
}
