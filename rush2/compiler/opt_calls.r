// What functions promise and take: attributes that follow from the body, a call of the function itself
// at the end becomes a loop, parameters and results that nobody needs go.

// ---- attributes -------------------------------------------------------------------------------------
// What the body of f allows to say, calls inside its own group left out: pure, reads, total
fn at_body(mut m: Ir, mut o: Opt, f: int) -> int {
    mut all = A_PURE() + A_READS() + A_TOTAL()
    mut i = 0
    while i < o.g.order.n && all != 0 {
        let b = o.g.order.d[i]
        mut v = m.blk.first[b]
        while v >= 0 {
            let op = m.ins.op[v]
            if (m.ops.flags[op] & 58) != 0 || op == O_LOAD() { all = all & at_ins(m, o, f, v) }
            if (op >= O_VSQADD() && op <= O_CHKQC() || op == O_QCGET()) { all = all & A_TOTAL() }
            v = m.ins.nx[v]
        }
        if o.g.header.d[b] == b && (all & A_TOTAL()) != 0 { if !ends_soon(m, o, b) { all -= A_TOTAL() } }
        i += 1
    }
    if (all & A_PURE()) != 0 { all = all & (A_PURE() + A_TOTAL()) }
    return all
}

// The promises that instruction v leaves standing
fn at_ins(m: Ir, o: Opt, f: int, v: int) -> int {
    let op = m.ins.op[v]
    let any = A_PURE() + A_READS() + A_TOTAL()
    if op == O_LOAD() { return if own_or_fixed(m, o, m.ins.a[v]) { any } else { any - A_PURE() } }
    if op == O_STORE() || op == O_MFILL() { return if is_slot_of(m, m.ins.a[v]) { any } else { A_TOTAL() } }
    if op == O_MCOPY() {
        if !is_slot_of(m, m.ins.a[v]) { return A_TOTAL() }
        return if own_or_fixed(m, o, m.ins.b[v]) { any } else { any - A_PURE() }
    }
    if op_is_call(op) {
        let g = called_fun(m, v)
        if g >= 0 { if o.cg.scc.d[g] == o.cg.scc.d[f] { return any } }
        let a = call_attr(m, v)
        let effect = if (a & A_PURE()) != 0 { A_PURE() + A_READS() } else { a & A_READS() }
        return effect + (a & A_TOTAL())
    }
    if op == O_RET() || op == O_UNREACH() || op == O_JMP() || op == O_BR() || op == O_SWITCH() || op == O_PARAM() { return any }
    if (m.ops.flags[op] & 24) != 0 { return A_TOTAL() }
    if (m.ops.flags[op] & 32) != 0 || op == O_TRAP() { return any - A_TOTAL() }
    return any
}

fn is_slot_of(m: Ir, p: int) -> bool {
    let r = mem_root(m, p, 8)
    if r < 0 { return false }
    return m.ins.op[r] == O_SLOT()
}

fn own_or_fixed(m: Ir, o: Opt, p: int) -> bool {
    let r = mem_root(m, p, 8)
    if r < 0 { return false }
    if m.ins.op[r] == O_SLOT() { return true }
    if m.ins.op[r] != O_ADDR() { return false }
    let d = dat_find(m, o, m.ins.x[r])
    if d < 0 { return false }
    return m.dat.mode.d[d] == 0
}

// Does the loop with header h end? A counter that goes one step in each round towards a limit
// that does not change, tested in every round.
fn ends_soon(m: Ir, mut o: Opt, h: int) -> bool {
    let s = next_stamp(o)
    o.bseen.d[h] = s
    o.list.n = 0
    mut i = 0
    while i < n_preds(o.g, h) {
        let p = pred_at(o.g, h, i)
        if dominates(o.g, h, p) && o.bseen.d[p] != s {
            o.bseen.d[p] = s
            ints_push(o.list, p)
        }
        i += 1
    }
    // The blocks of the loop, back from its ends
    i = 0
    while i < o.list.n {
        let b = o.list.d[i]
        mut j = 0
        while j < n_preds(o.g, b) {
            let p = pred_at(o.g, b, j)
            if o.bseen.d[p] != s {
                o.bseen.d[p] = s
                ints_push(o.list, p)
            }
            j += 1
        }
        i += 1
    }
    if ends_at(m, o, h, h, s) { return true }
    i = 0
    while i < o.list.n {
        if ends_at(m, o, h, o.list.d[i], s) { return true }
        i += 1
    }
    return false
}

// Is block e passed in every round, and does its branch end the loop in time?
fn ends_at(m: Ir, o: Opt, h: int, e: int, s: int) -> bool {
    let t = m.blk.last[e]
    if m.ins.op[t] != O_BR() { return false }
    let yes = o.bseen.d[m.ins.b[t]] == s
    if yes == (o.bseen.d[m.ins.c[t]] == s) { return false }
    mut i = 0
    while i < n_preds(o.g, h) {
        let p = pred_at(o.g, h, i)
        if dominates(o.g, h, p) && !dominates(o.g, e, p) { return false }
        i += 1
    }
    let c = m.ins.a[t]
    if m.ins.op[c] != O_ICMP() { return false }
    let cc = if yes { m.ins.k[c] & 255 } else { cond_not(m.ins.k[c] & 255) }
    return ends_by(m, o, h, m.ins.a[c], cc, m.ins.b[c]) || ends_by(m, o, h, m.ins.b[c], cond_swap(cc), m.ins.a[c])
}

// The loop goes on while x cc n
fn ends_by(m: Ir, o: Opt, h: int, x: int, cc: int, n: int) -> bool {
    if m.ins.blk[n] == h || !dominates(o.g, m.ins.blk[n], h) { return false }
    let i = if is_opc(m, x, O_ADD()) && m.ins.op[x] == O_ADD() { m.ins.a[x] } else { x }
    if m.ins.op[i] != O_PHI() || m.ins.blk[i] != h { return false }
    mut by = 0
    mut j = 0
    while j < m.ins.b[i] {
        if dominates(o.g, h, m.pool.d[m.ins.a[i] + 2 * j]) {
            let u = use_at(m, i, j)
            if !is_opc(m, u, O_ADD()) || m.ins.a[u] != i { return false }
            if by != 0 && right_num(m, u) != by { return false }
            by = right_num(m, u)
        }
        j += 1
    }
    if by == 1 { return cc == C_LT() || cc == C_ULT() || cc == C_NE() }
    if by == 0 - 1 { return cc == C_GT() || cc == C_UGT() || cc == C_NE() }
    if !is_constant(m, n) || m.ins.ty[i] != T_I64() { return false }
    let limit = m.ins.x[n]
    if by > 0 && by < 1 << 32 { return (cc == C_LT() || cc == C_LE()) && limit < 1 << 62 }
    return by < 0 && by > 0 - (1 << 32) && (cc == C_GT() || cc == C_GE()) && limit > 0 - (1 << 62)
}

fn has_return(m: Ir, o: Opt) -> bool {
    mut i = 0
    while i < o.g.order.n {
        if m.ins.op[m.blk.last[o.g.order.d[i]]] == O_RET() { return true }
        i += 1
    }
    return false
}

// Functions first .. last - 1 of the order form one group and are optimised: their attributes.
// o.cg.mine has what at_body said about each
fn at_group(mut m: Ir, mut o: Opt, first: int, last: int) {
    mut all = A_PURE() + A_READS() + A_TOTAL()
    mut i = first
    while i < last {
        let mine = o.cg.mine.d[o.cg.order.d[i]]
        // Pure is the stronger promise
        all = all & (if (mine & A_PURE()) != 0 { mine + A_READS() } else { mine })
        i += 1
    }
    if o.cg.loops.d[o.cg.order.d[first]] == 1 { all = all & (A_PURE() + A_READS()) }
    if (all & A_PURE()) != 0 { all = all & (A_PURE() + A_TOTAL()) }
    i = first
    while i < last {
        let f = o.cg.order.d[i]
        let has = m.fun.attr[f]
        m.fun.attr[f] = if (all & A_PURE()) != 0 && (has & A_READS()) != 0 { bor(has - A_READS(), all) } else { bor(has, all) }
        i += 1
    }
}

// ---- a call of the function itself at the end -------------------------------------------------------------
// The value that leaves the function as result i when block b goes on; b ends in a return or in a jump
// to a block that has only phis and a return. -1 = something else happens on the way
fn last_value(m: Ir, b: int, i: int) -> int {
    let t = m.blk.last[b]
    if m.ins.op[t] == O_RET() { return m.pool.d[m.ins.a[t] + i] }
    let r = m.blk.last[m.ins.b[t]]
    let x = m.pool.d[m.ins.a[r] + i]
    if m.ins.op[x] == O_PHI() && m.ins.blk[x] == m.ins.b[t] { return phi_on(m, x, b) }
    return x
}

fn ends_in_return(m: Ir, b: int) -> bool {
    let t = m.blk.last[b]
    if m.ins.op[t] == O_RET() { return true }
    if m.ins.op[t] != O_JMP() { return false }
    let to = m.ins.b[t]
    mut v = m.blk.first[to]
    while m.ins.op[v] == O_PHI() { v = m.ins.nx[v] }
    return m.ins.op[v] == O_RET()
}

// The call at the end of block b when it calls f and its results are the results of f, else -1
fn last_call(m: Ir, f: int, b: int) -> int {
    if !ends_in_return(m, b) { return 0 - 1 }
    mut v = m.ins.pv[m.blk.last[b]]
    while v >= 0 && m.ins.op[max2(v, 0)] == O_PROJ() { v = m.ins.pv[v] }
    if v < 0 { return 0 - 1 }
    if called_fun(m, v) != f { return 0 - 1 }
    mut i = 0
    while i < m.fun.nrets[f] {
        let x = last_value(m, b, i)
        let same = if i == 0 { x == v } else { m.ins.op[x] == O_PROJ() && m.ins.a[x] == v && m.ins.x[x] == i }
        if !same { return 0 - 1 }
        i += 1
    }
    return v
}

// Turns such calls into jumps to the start. The slots of the function must not be known to the call.
fn tail_loop(mut m: Ir, mut o: Opt, f: int) -> bool {
    if o.cg.loops.d[f] == 0 { return false }
    o.cg.todo.n = 0
    mut i = 0
    while i < o.g.order.n {
        let v = last_call(m, f, o.g.order.d[i])
        if v >= 0 { ints_push(o.cg.todo, v) }
        i += 1
    }
    if o.cg.todo.n == 0 { return acc_tail_loop(m, o, f) }
    gv_room(o, m)
    gv_open_slots(m, o)
    i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            if m.ins.op[v] == O_SLOT() && o.gv.open.d[v] == 1 { return false }
            v = m.ins.nx[v]
        }
        i += 1
    }
    m.curfn = f
    loop_head(m, o, f)
    o.cg.uses.d[f] -= o.cg.todo.n
    o.changed += 1
    if is_alone(m, o, f) { o.cg.loops.d[f] = 0 }
    return true
}

// A scalar recurrence with overlapping subproblems. The first call visits
// n-1 before any operation that could fail. Thus the original evaluation
// completes the non-base cases in ascending order, starting at the bound.
// Keep the last few results in phis, retaining the operations and trap sites
// of one step. No loads, stores, other calls or conditional steps are allowed.
fn rec_distance(m: Ir, arg: int, n: int) -> int {
    let op = m.ins.op[arg]
    if op != O_SSUBT() && op != O_SUB() && op != O_ADD() && op != O_SADDT() { return 0 }
    if m.ins.a[arg] != n || !is_constant(m, m.ins.b[arg]) { return 0 }
    let d = m.ins.x[m.ins.b[arg]]
    if d < 0 - 64 || d > 64 { return 0 }
    return if op == O_SUB() || op == O_SSUBT() { d } else { 0 - d }
}

fn rec_window(mut m: Ir, mut o: Opt, f: int) -> bool {
    if o.cg.loops.d[f] == 0 || o.g.order.n != 3 || m.fun.nparams[f] != 1 || m.fun.nrets[f] != 1 { return false }
    if (m.fun.attr[f] & A_NOINLINE()) != 0 { return false }
    let entry = m.fun.first[f]
    let br = m.blk.last[entry]
    if m.ins.op[br] != O_BR() { return false }
    let cmp = m.ins.a[br]
    let n = param_row(m, f, 0)
    if n < 0 || m.ins.ty[n] != T_I64() || m.pool.d[m.fun.rets[f]] != T_I64() { return false }
    if m.ins.op[cmp] != O_ICMP() || (m.ins.k[cmp] & 255) != C_LT() || m.ins.a[cmp] != n || !is_constant(m, m.ins.b[cmp]) { return false }
    let start = m.ins.b[cmp]
    if m.ins.x[start] < LP_MIN() + 64 { return false }
    mut v = m.blk.first[entry]
    while v != br {
        if v != n && v != cmp && !is_constant(m, v) { return false }
        v = m.ins.nx[v]
    }
    let base = m.ins.b[br]
    let step = m.ins.c[br]
    let bret = m.blk.last[base]
    let ret = m.blk.last[step]
    if m.ins.op[bret] != O_RET() || m.ins.op[ret] != O_RET() || m.blk.first[base] != bret { return false }
    let init = use_at(m, bret, 0)
    if init != n && !is_constant(m, init) { return false }

    mut calls = ints_new(4)
    // With no unit step the window can compute extra values. Only
    // total arithmetic is safe there. A checked n-d cannot underflow
    // because of the lower bound on start above.
    mut unit_first = false
    mut checked = false
    mut width = 0
    v = m.blk.first[step]
    while v != ret {
        let op = m.ins.op[v]
        if called_fun(m, v) == f {
            let d = rec_distance(m, use_at(m, v, 0), n)
            if d <= 0 { return false }
            if calls.n == 0 { unit_first = d == 1 }
            width = max2(width, d)
            ints_push(calls, v)
        } else if op == O_SADDT() || op == O_SSUBT() || op == O_SMULT() {
            if rec_distance(m, v, n) <= 0 {
                if calls.n == 0 { return false }
                checked = true
            }
        } else if (op < O_ADD() || op > O_XOR()) && op != O_CONST() { return false }
        v = m.ins.nx[v]
    }
    if calls.n < 2 || (checked && !unit_first) { return false }

    m.curfn = f
    m.pos = m.ins.pos[br]
    let first = m.blk.first[step]
    let index = lp_phi(m, step, T_I64())
    lp_phi_add(m, index, entry, start)
    mut last = ints_new(width)
    for i in irange(0, width) {
        let x = if init == n { put_number(m, br, T_I64(), m.ins.x[start] - i - 1) } else { init }
        let p = lp_phi(m, step, T_I64())
        lp_phi_add(m, p, entry, x)
        ints_push(last, p)
    }
    for i in irange(0, calls.n) {
        let c = calls.d[i]
        let d = rec_distance(m, use_at(m, c, 0), n)
        replace_with(m, c, last.d[d - 1])
        ins_remove(m, c)
    }
    // Only the step uses the running index. Keep the original argument
    // for the initial branch, base return and final comparison.
    v = first
    while v >= 0 {
        resolve_uses(m, v)
        for k in irange(0, n_uses(m, v)) { if use_at(m, v, k) == n { set_use(m, v, k, index) } }
        v = m.ins.nx[v]
    }
    let value = use_at(m, ret, 0)
    let exit = blk_new(m)
    blk_place_after(m, exit, step)
    ins_unlink(m, ret)
    ins_link_last(m, ret, exit)
    m.cur = step
    let next = ir_bin(m, O_ADD(), T_I64(), index, ir_const(m, T_I64(), 1))
    lp_phi_add(m, index, step, next)
    for i in irange(0, width) { lp_phi_add(m, last.d[i], step, if i == 0 { value } else { last.d[i - 1] }) }
    ir_br(m, ir_cmp(m, C_LT(), T_I64(), index, n), step, exit)
    o.cg.uses.d[f] -= calls.n
    o.cg.loops.d[f] = 0
    return true
}

// ---- accumulator tail-recursion elimination --------------------------------------------------------
fn acc_is_op(op: int) -> bool {
    return op == O_ADD() || op == O_MUL() || op == O_OR() || op == O_XOR() || op == O_SADDT()
}

fn acc_nonneg(m: Ir, f: int, v: int, rty: int, depth: int) -> bool {
    if depth > 8 || v < 0 { return false }
    if is_constant(m, v) {
        let x = m.ins.x[v]
        return if rty == T_I32() { sx32(x) >= 0 } else { x >= 0 }
    }
    if called_fun(m, v) == f { return true }
    if m.ins.op[v] == O_SADDT() {
        return acc_nonneg(m, f, m.ins.a[v], rty, depth + 1) && acc_nonneg(m, f, m.ins.b[v], rty, depth + 1)
    }
    return false
}

fn acc_in_list(list: Ints, from: int, v: int) -> bool {
    mut i = from
    while i < list.n {
        if list.d[i] == v { return true }
        i += 1
    }
    return false
}

// Matches ret res in block b where res is an associative/commutative chain ending in a self-call to f.
// Appends (other_val, trap_site, pos) to terms and matched op nodes to ops. Returns self-call row or -1.
fn acc_match_block(m: Ir, o: Opt, f: int, b: int, want_op: int, rty: int, mut ops: Ints, mut terms: Ints) -> int {
    let rt = m.blk.last[b]
    if rt < 0 || m.ins.op[rt] != O_RET() { return 0 - 1 }
    let res = m.pool.d[m.ins.a[rt]]
    if !acc_is_op(m.ins.op[res]) || m.ins.blk[res] != b || m.ins.ty[res] != rty { return 0 - 1 }
    let op = m.ins.op[res]
    if want_op >= 0 && op != want_op { return 0 - 1 }
    let op_from = ops.n
    let term_from = terms.n
    mut cur = res
    mut call = 0 - 1
    mut steps = 0
    while steps < 8 {
        if m.ins.op[cur] != op || m.ins.blk[cur] != b || m.ins.ty[cur] != rty { ops.n = op_from ; terms.n = term_from ; return 0 - 1 }
        if o.uses.d[cur] != 1 { ops.n = op_from ; terms.n = term_from ; return 0 - 1 }
        ints_push(ops, cur)
        let a = m.ins.a[cur]
        let c = m.ins.b[cur]
        let ca = called_fun(m, a) == f && m.ins.blk[a] == b && o.uses.d[a] == 1
        let cc = called_fun(m, c) == f && m.ins.blk[c] == b && o.uses.d[c] == 1
        if ca || cc {
            call = if cc { c } else { a }
            let other = if cc { a } else { c }
            ints_push(terms, other)
            ints_push(terms, m.ins.x[cur])
            ints_push(terms, m.ins.pos[cur])
            break
        }
        let oa = m.ins.op[a] == op && m.ins.blk[a] == b && o.uses.d[a] == 1
        let oc = m.ins.op[c] == op && m.ins.blk[c] == b && o.uses.d[c] == 1
        if oa {
            ints_push(terms, c)
            ints_push(terms, m.ins.x[cur])
            ints_push(terms, m.ins.pos[cur])
            cur = a
        } else if oc {
            ints_push(terms, a)
            ints_push(terms, m.ins.x[cur])
            ints_push(terms, m.ins.pos[cur])
            cur = c
        } else {
            ops.n = op_from
            terms.n = term_from
            return 0 - 1
        }
        steps += 1
    }
    if call < 0 { ops.n = op_from ; terms.n = term_from ; return 0 - 1 }
    // Ensure nothing between call and ret has side effects or escapes the matched chain
    mut w = m.ins.nx[call]
    while w >= 0 && w != rt {
        if !acc_in_list(ops, op_from, w) { ops.n = op_from ; terms.n = term_from ; return 0 - 1 }
        w = m.ins.nx[w]
    }
    if w != rt { ops.n = op_from ; terms.n = term_from ; return 0 - 1 }
    return call
}

fn acc_tail_loop(mut m: Ir, mut o: Opt, f: int) -> bool {
    if o.cg.loops.d[f] == 0 || m.fun.nrets[f] != 1 { return false }
    let rty = m.pool.d[m.fun.rets[f]]
    if rty != T_I32() && rty != T_I64() { return false }
    gv_room(o, m)
    gv_open_slots(m, o)
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            if m.ins.op[v] == O_SLOT() && o.gv.open.d[v] == 1 { return false }
            v = m.ins.nx[v]
        }
        i += 1
    }
    count_uses(m, o)
    mut calls = ints_new(8)
    mut all_ops = ints_new(16)
    mut all_terms = ints_new(48)
    mut op_start = ints_new(8)
    mut op_count = ints_new(8)
    mut term_start = ints_new(8)
    mut term_count = ints_new(8)
    mut base_rets = ints_new(8)
    mut acc_op = 0 - 1
    mut any_site = 0
    i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        let rt = m.blk.last[b]
        if rt >= 0 && m.ins.op[rt] == O_RET() {
            let os = all_ops.n
            let ts = all_terms.n
            let c = acc_match_block(m, o, f, b, acc_op, rty, all_ops, all_terms)
            if c >= 0 {
                if acc_op < 0 {
                    acc_op = m.ins.op[all_ops.d[os]]
                    any_site = m.ins.x[all_ops.d[os]]
                }
                ints_push(calls, c)
                ints_push(op_start, os)
                ints_push(op_count, all_ops.n - os)
                ints_push(term_start, ts)
                ints_push(term_count, all_terms.n - ts)
            } else {
                ints_push(base_rets, rt)
            }
        }
        i += 1
    }
    if calls.n == 0 || base_rets.n == 0 { return false }
    // For checked signed addition, reassociation is only exact when all results and terms are >= 0
    if acc_op == O_SADDT() {
        i = 0
        while i < base_rets.n {
            let rv = m.pool.d[m.ins.a[base_rets.d[i]]]
            if !acc_nonneg(m, f, rv, rty, 0) { return false }
            i += 1
        }
        i = 0
        while i < all_terms.n {
            if !acc_nonneg(m, f, all_terms.d[i], rty, 0) { return false }
            i += 3
        }
    }
    // Transform f into a loop with an accumulator phi
    m.curfn = f
    let entry = m.fun.first[f]
    let id_val = if acc_op == O_MUL() { 1 } else { 0 }
    mut mark = put_in(m, m.blk.first[entry], O_UNDEF(), T_I32(), 0 - 1, 0 - 1, 0, 0)
    mut v = m.ins.nx[mark]
    o.list.n = 0
    while v >= 0 {
        let next = m.ins.nx[v]
        if is_rooted(m.ins.op[v]) || m.ins.op[v] == O_PARAM() {
            ins_unlink(m, v)
            ins_link_before(m, v, mark)
            if m.ins.op[v] == O_PARAM() { ints_push(o.list, v) }
        }
        v = next
    }
    let acc_init = put_in(m, mark, O_CONST(), rty, 0 - 1, 0 - 1, id_val, 0)
    let head = split_after(m, mark)
    ins_remove(m, mark)
    m.cur = entry
    ir_jmp(m, head)
    // Parameter phis
    i = 0
    while i < o.list.n {
        let p = o.list.d[i]
        let at = m.pool.n
        ints_push(m.pool, entry)
        ints_push(m.pool, p)
        mut j = 0
        while j < calls.n {
            ints_push(m.pool, m.ins.blk[calls.d[j]])
            ints_push(m.pool, use_at(m, calls.d[j], m.ins.x[p]))
            j += 1
        }
        let phi = put_in(m, m.blk.first[head], O_PHI(), m.ins.ty[p], at, 1 + calls.n, 0, 0)
        o.list.d[i] = phi
        m.ins.fwd[p] = phi
        i += 1
    }
    // Accumulator phi (placeholder values for tail edges, filled below)
    let acc_at = m.pool.n
    ints_push(m.pool, entry)
    ints_push(m.pool, acc_init)
    mut j = 0
    while j < calls.n {
        ints_push(m.pool, m.ins.blk[calls.d[j]])
        ints_push(m.pool, acc_init)
        j += 1
    }
    let acc_phi = put_in(m, m.blk.first[head], O_PHI(), rty, acc_at, 1 + calls.n, 0, 0)
    // Rewrite base-case returns: ret op(acc_phi, rv)
    i = 0
    while i < base_rets.n {
        let rt = base_rets.d[i]
        let rv = m.pool.d[m.ins.a[rt]]
        m.pos = m.ins.pos[rt]
        let combined = put_in(m, rt, acc_op, rty, acc_phi, rv, any_site, 0)
        m.pool.d[m.ins.a[rt]] = combined
        i += 1
    }
    // Rewrite tail-call blocks: accumulate terms onto acc_phi and jump to head
    i = 0
    while i < calls.n {
        let call = calls.d[i]
        let b = m.ins.blk[call]
        let rt = m.blk.last[b]
        mut acc_cur = acc_phi
        // Terms were collected from ret upwards; emit innermost first
        mut k = term_count.d[i] - 3
        while k >= 0 {
            let tv = all_terms.d[term_start.d[i] + k]
            let site = all_terms.d[term_start.d[i] + k + 1]
            let pos = all_terms.d[term_start.d[i] + k + 2]
            m.pos = pos
            acc_cur = put_in(m, rt, acc_op, rty, acc_cur, tv, site, 0)
            k -= 3
        }
        m.pool.d[acc_at + 2 * (1 + i) + 1] = acc_cur
        // Remove old chain ops, call, and ret
        mut q = 0
        while q < op_count.d[i] {
            ins_remove(m, all_ops.d[op_start.d[i] + q])
            q += 1
        }
        ins_remove(m, call)
        ins_remove(m, rt)
        m.cur = b
        ir_jmp(m, head)
        i += 1
    }
    in_settle(m, o, f)
    // Restore entry -> original parameter in param phis
    i = 0
    while i < o.list.n {
        let phi = o.list.d[i]
        mut p = m.blk.first[entry]
        while m.ins.op[p] != O_PARAM() || m.ins.fwd[p] != phi { p = m.ins.nx[p] }
        m.ins.fwd[p] = p
        m.pool.d[m.ins.a[phi] + 1] = p
        i += 1
    }
    // Peel a simple constant base-case check into entry so leaf calls skip acc_init and op(id, c)
    if calls.n == 1 && base_rets.n == 1 && o.list.n == 1 {
        let br = m.blk.last[head]
        let rt = base_rets.d[0]
        let bb = m.ins.blk[rt]
        let cmp = if m.ins.op[br] == O_BR() { m.ins.a[br] } else { 0 - 1 }
        if cmp >= 0 && m.ins.op[cmp] == O_ICMP() && m.ins.blk[cmp] == head && m.ins.b[br] == bb && is_constant(m, m.ins.b[cmp]) && m.ins.a[cmp] == o.list.d[0] {
            let rv = m.ins.b[m.ins.pv[rt]]
            if m.ins.op[m.ins.pv[rt]] == acc_op && is_constant(m, rv) && m.ins.nx[cmp] == br {
                let p0 = m.pool.d[m.ins.a[o.list.d[0]] + 1]
                let e_jmp = m.blk.last[entry]
                let e_base = blk_new(m) ; blk_place_after(m, e_base, entry)
                let e_cmp = put_in(m, e_jmp, O_ICMP(), T_I32(), p0, m.ins.b[cmp], 0, m.ins.k[cmp])
                ins_remove(m, e_jmp)
                m.cur = entry
                ir_br(m, e_cmp, e_base, head)
                m.cur = e_base
                m.pos = m.ins.pos[rt]
                let ra = m.pool.n
                ints_push(m.pool, rv)
                emit(m, O_RET(), T_NONE(), ra, 1, 0 - 1, 0, 0)
            }
        }
    }
    o.cg.uses.d[f] -= calls.n
    o.changed += 1
    if is_alone(m, o, f) { o.cg.loops.d[f] = 0 }
    return true
}

// Does f call no function of its own group any more?
fn is_alone(m: Ir, o: Opt, f: int) -> bool {
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let g = called_fun(m, v)
            if g >= 0 { if o.cg.scc.d[g] == o.cg.scc.d[f] { return false } }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    return true
}

// The parameters stay in front, everything else goes behind phis of a new block
fn loop_head(mut m: Ir, mut o: Opt, f: int) {
    let entry = m.fun.first[f]
    mut mark = put_in(m, m.blk.first[entry], O_UNDEF(), T_I32(), 0 - 1, 0 - 1, 0, 0)
    mut v = m.ins.nx[mark]
    o.list.n = 0
    while v >= 0 {
        let next = m.ins.nx[v]
        if is_rooted(m.ins.op[v]) || m.ins.op[v] == O_PARAM() {
            ins_unlink(m, v)
            ins_link_before(m, v, mark)
            if m.ins.op[v] == O_PARAM() { ints_push(o.list, v) }
        }
        v = next
    }
    let head = split_after(m, mark)
    ins_remove(m, mark)
    m.cur = entry
    ir_jmp(m, head)
    // One phi for each parameter that is used
    mut i = 0
    while i < o.list.n {
        let p = o.list.d[i]
        let at = m.pool.n
        ints_push(m.pool, entry)
        ints_push(m.pool, p)
        mut j = 0
        while j < o.cg.todo.n {
            ints_push(m.pool, m.ins.blk[o.cg.todo.d[j]])
            ints_push(m.pool, use_at(m, o.cg.todo.d[j], m.ins.x[p]))
            j += 1
        }
        let phi = put_in(m, m.blk.first[head], O_PHI(), m.ins.ty[p], at, 1 + o.cg.todo.n, 0, 0)
        o.list.d[i] = phi
        // Uses of the parameter mean the phi now, except in the phi itself
        m.ins.fwd[p] = phi
        i += 1
    }
    i = 0
    while i < o.cg.todo.n {
        let call = o.cg.todo.d[i]
        let b = m.ins.blk[call]
        let t = m.blk.last[b]
        if m.ins.op[t] == O_JMP() { fl_drop_edge(m, o, b, m.ins.b[t]) }
        while m.blk.last[b] != call { ins_remove(m, m.blk.last[b]) }
        ins_remove(m, call)
        m.cur = b
        ir_jmp(m, head)
        i += 1
    }
    in_settle(m, o, f)
    // The pairs that come from the entry lost the parameter to the phi, they get it back
    i = 0
    while i < o.list.n {
        let phi = o.list.d[i]
        mut p = m.blk.first[entry]
        while m.ins.op[p] != O_PARAM() || m.ins.fwd[p] != phi { p = m.ins.nx[p] }
        m.ins.fwd[p] = p
        m.pool.d[m.ins.a[phi] + 1] = p
        i += 1
    }
}

// ---- parameters and results ------------------------------------------------------------------------------------
// May the way f is called be changed?
fn is_private(m: Ir, o: Opt, f: int) -> bool {
    return m.fun.first[f] >= 0 && o.cg.taken.d[f] == 0 && (m.fun.attr[f] & A_EXPORT()) == 0 && !name_is(m.names, m.fun.name[f], "main")
}

// Counts the uses of all values of the module
fn count_all(m: Ir, mut o: Opt) {
    ints_fill(o.uses, m.ins.n, 0)
    mut f = 0
    while f < m.fun.n {
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                mut j = n_uses(m, v) - 1
                while j >= 0 {
                    let u = use_at(m, v, j)
                    if u >= 0 { o.uses.d[u] += 1 }
                    j -= 1
                }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
        f += 1
    }
}

// Sites of each function as a list: o.cg.head, o.cg.next hold indexes of o.cg.site
fn list_sites(m: Ir, mut o: Opt) {
    ints_fill(o.cg.head, m.fun.n, 0 - 1)
    ints_fill(o.cg.next, o.cg.site.n, 0 - 1)
    mut i = 0
    while i < o.cg.site.n {
        let g = o.cg.who.d[i]
        o.cg.next.d[i] = o.cg.head.d[g]
        o.cg.head.d[g] = i
        i += 1
    }
}

// The constant (or address) that every call passes as parameter i, -1 when there is none.
// A call inside g may pass the parameter on.
fn same_argument(m: Ir, o: Opt, g: int, i: int) -> int {
    mut same = 0 - 1
    mut e = o.cg.head.d[g]
    while e >= 0 {
        let u = live(m, use_at(m, o.cg.site.d[e], i))
        let op = m.ins.op[u]
        let through = op == O_PARAM() && m.ins.x[u] == i && m.blk.fun[m.ins.blk[u]] == g
        if !through {
            if op != O_CONST() && op != O_ADDR() { return 0 - 1 }
            if same >= 0 { if m.ins.op[same] != op || m.ins.x[same] != m.ins.x[u] { return 0 - 1 } }
            same = u
        }
        e = o.cg.next.d[e]
    }
    return same
}

fn param_row(m: Ir, g: int, i: int) -> int {
    mut v = m.blk.first[m.fun.first[g]]
    while v >= 0 {
        if m.ins.op[v] == O_PARAM() && m.ins.x[v] == i { return v }
        v = m.ins.nx[v]
    }
    return 0 - 1
}

// Is parameter i of g read only to be passed on as parameter i of g?
fn param_idle(m: Ir, mut o: Opt, g: int, i: int) -> bool {
    let p = param_row(m, g, i)
    if p < 0 { return true }
    mut left = o.uses.d[p]
    if left == 0 { return true }
    if o.cg.loops.d[g] == 0 { return false }
    mut e = o.cg.head.d[g]
    while e >= 0 {
        if use_at(m, o.cg.site.d[e], i) == p { left -= 1 }
        e = o.cg.next.d[e]
    }
    return left == 0
}

// What result i of g always is: a constant row, else -1
fn same_result(m: Ir, g: int, i: int) -> int {
    mut same = 0 - 1
    mut b = m.fun.first[g]
    while b >= 0 {
        let t = m.blk.last[b]
        if m.ins.op[t] == O_RET() {
            let u = live(m, use_at(m, t, i))
            if m.ins.op[u] != O_CONST() { return 0 - 1 }
            if same >= 0 { if m.ins.x[same] != m.ins.x[u] { return 0 - 1 } }
            same = u
        }
        b = m.blk.nx[b]
    }
    return same
}

// Is result i of g read by any call?
fn result_read(m: Ir, o: Opt, g: int, i: int) -> bool {
    mut e = o.cg.head.d[g]
    while e >= 0 {
        let v = o.cg.site.d[e]
        if i == 0 {
            // The further results are uses of the call too
            mut mine = o.uses.d[v]
            mut p = m.ins.nx[v]
            while m.ins.op[p] == O_PROJ() && m.ins.a[p] == v {
                mine -= 1
                p = m.ins.nx[p]
            }
            if mine > 0 { return true }
        } else {
            mut p = m.ins.nx[v]
            while m.ins.op[p] == O_PROJ() && m.ins.a[p] == v {
                if m.ins.x[p] == i && o.uses.d[p] > 0 { return true }
                p = m.ins.nx[p]
            }
        }
        e = o.cg.next.d[e]
    }
    return false
}

// One round over all private functions, callers first, so that constants travel down.
// o.cg.redo marks the functions that have to be optimised once more.
fn signatures(mut m: Ir, mut o: Opt) -> bool {
    mut h = 0
    while h < m.fun.n {
        gather_projs(m, h)
        h += 1
    }
    cg_build(m, o)
    list_sites(m, o)
    count_all(m, o)
    ints_fill(o.cg.redo, m.fun.n, 0)
    let before = o.changed
    mut i = o.cg.order.n - 1
    while i >= 0 {
        let g = o.cg.order.d[i]
        if is_private(m, o, g) && o.cg.head.d[g] >= 0 { sig_one(m, o, g) }
        i -= 1
    }
    mut f = 0
    while f < m.fun.n {
        if o.cg.redo.d[f] == 1 { in_settle(m, o, f) }
        f += 1
    }
    return o.changed != before
}

fn sig_one(mut m: Ir, mut o: Opt, g: int) {
    let np = m.fun.nparams[g]
    let nr = m.fun.nrets[g]
    // Parameters that are the same constant everywhere
    mut i = 0
    while i < np {
        let p = param_row(m, g, i)
        if p >= 0 {
            if o.uses.d[p] > 0 {
                let c = same_argument(m, o, g, i)
                if c >= 0 {
                    let k = put_in(m, p, m.ins.op[c], m.ins.ty[p], 0 - 1, 0 - 1, m.ins.x[c], 0)
                    ints_to(o.uses, m.ins.n, 0)
                    o.uses.d[k] = o.uses.d[p]
                    o.uses.d[p] = 0
                    m.ins.fwd[p] = k
                    o.cg.redo.d[g] = 1
                }
            }
        }
        i += 1
    }
    // o.list: parameter to its new number, -1 = gone; o.work: result to its new number, -1 = not read, -2 - c = constant c
    o.list.n = 0
    o.work.n = 0
    mut left = 0
    i = 0
    while i < np {
        if param_idle(m, o, g, i) { ints_push(o.list, 0 - 1) } else { ints_push(o.list, left) ; left += 1 }
        i += 1
    }
    mut stay = 0
    i = 0
    while i < nr {
        let c = same_result(m, g, i)
        if c >= 0 { ints_push(o.work, 0 - 2 - c) }
        else if !result_read(m, o, g, i) { ints_push(o.work, 0 - 1) }
        else { ints_push(o.work, stay) ; stay += 1 }
        i += 1
    }
    if left == np && stay == nr { return }
    o.changed += 1
    o.cg.redo.d[g] = 1
    sig_sites(m, o, g, left, stay)
    sig_body(m, o, g, left, stay)
}

fn sig_sites(mut m: Ir, mut o: Opt, g: int, params: int, results: int) {
    mut e = o.cg.head.d[g]
    while e >= 0 {
        let v = o.cg.site.d[e]
        o.cg.redo.d[m.blk.fun[m.ins.blk[v]]] = 1
        let at = m.pool.n
        mut i = 0
        while i < o.list.n {
            if o.list.d[i] >= 0 { ints_push(m.pool, use_at(m, v, i)) }
            i += 1
        }
        m.pos = m.ins.pos[v]
        let w = put_in(m, v, O_CALL(), 0, at, params, m.ins.x[v], m.ins.k[v])
        o.cg.site.d[e] = w
        // The results, new ones behind the new call
        i = 0
        while i < o.work.n {
            let old = if i == 0 { v } else { proj_row(m, v, i) }
            let to = o.work.d[i]
            if old >= 0 {
                let ty = m.pool.d[m.fun.rets[g] + i]
                if to == 0 {
                    m.ins.ty[w] = ty
                    m.ins.fwd[old] = w
                } else if to > 0 {
                    let taken = put_in(m, v, O_PROJ(), ty, w, 0 - 1, to, 0)
                    m.ins.fwd[old] = taken
                } else if to <= 0 - 2 {
                    known_early(o, m, old)
                    let made = put_number(m, v, ty, 0)
                    m.ins.fwd[old] = made
                    m.ins.x[m.ins.fwd[old]] = m.ins.x[0 - 2 - to]
                }
            }
            i += 1
        }
        if results > 0 && m.ins.ty[w] == 0 { m.ins.ty[w] = sig_first(m, o, g) }
        sig_remove(m, v)
        ints_to(o.uses, m.ins.n, 1)
        e = o.cg.next.d[e]
    }
}

// Type of the result that is the first one now
fn sig_first(m: Ir, o: Opt, g: int) -> int {
    mut i = 0
    while o.work.d[i] != 0 { i += 1 }
    return m.pool.d[m.fun.rets[g] + i]
}

fn proj_row(m: Ir, call: int, i: int) -> int {
    mut p = m.ins.nx[call]
    while m.ins.op[p] == O_PROJ() && m.ins.a[p] == call {
        if m.ins.x[p] == i { return p }
        p = m.ins.nx[p]
    }
    return 0 - 1
}

// The old call and its results
fn sig_remove(mut m: Ir, v: int) {
    mut p = m.ins.nx[v]
    while m.ins.op[p] == O_PROJ() && m.ins.a[p] == v {
        let next = m.ins.nx[p]
        ins_remove(m, p)
        p = next
    }
    ins_remove(m, v)
}

fn sig_body(mut m: Ir, mut o: Opt, g: int, params: int, results: int) {
    let at = m.pool.n
    mut i = 0
    while i < o.list.n {
        if o.list.d[i] >= 0 { ints_push(m.pool, m.pool.d[m.fun.params[g] + i]) }
        i += 1
    }
    let back = m.pool.n
    i = 0
    while i < o.work.n {
        if o.work.d[i] >= 0 { ints_push(m.pool, m.pool.d[m.fun.rets[g] + i]) }
        i += 1
    }
    mut b = m.fun.first[g]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let next = m.ins.nx[v]
            if m.ins.op[v] == O_PARAM() {
                let to = o.list.d[m.ins.x[v]]
                if to >= 0 { m.ins.x[v] = to } else { ins_remove(m, v) }
            } else if m.ins.op[v] == O_RET() {
                let list = m.pool.n
                i = 0
                while i < o.work.n {
                    if o.work.d[i] >= 0 { ints_push(m.pool, use_at(m, v, i)) }
                    i += 1
                }
                m.ins.a[v] = list
                m.ins.b[v] = results
            }
            v = next
        }
        b = m.blk.nx[b]
    }
    m.fun.params[g] = at
    m.fun.nparams[g] = params
    m.fun.rets[g] = back
    m.fun.nrets[g] = results
}
