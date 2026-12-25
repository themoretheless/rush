// Arms with checked steps become selections.
//
//   if c { x = 3 * x + 1 } else { x = x / 2 }        if c { n += 1 }
//
// The arm may fail, so nobody computes it ahead of its condition, and the branch stays. But what it computes is k * x + d with constants, and
// that fits exactly while x lies between two bounds. So both sides are computed without checks, a selection takes one, and one branch is left
// that is never taken: to the arm as it was when c holds and x lies outside. There one of its checks fails for certain, with its own message
// and place, and the block ends. It runs behind the loops and vectors, which know the arm in its first form.

// Steps of the arm in o.list: value, k, d. The value x they all begin with is o.at
fn fit_find(o: Opt, v: int) -> int {
    mut i = 0
    while i < o.list.n {
        if o.list.d[i] == v { return i }
        i += 3
    }
    return 0 - 1
}

// Quotients rounded down and up; b > 0
fn floor_div(a: int, b: int) -> int { return if a >= 0 || a % b == 0 { a / b } else { a / b - 1 } }
fn ceil_div(a: int, b: int) -> int { return if a <= 0 || a % b == 0 { a / b } else { a / b + 1 } }

fn is_checked_step(op: int) -> bool { return op == O_SADDT() || op == O_SSUBT() || op == O_SMULT() }

// The checked steps of arm b: true when they are of this form, all from one value. lo and hi are the bounds of x between which none fails
fn fit_arm(m: Ir, mut o: Opt, b: int, mut range: Ints) -> bool {
    o.list.n = 0
    o.roots.n = 0
    range.n = 0
    ints_push(range, MIN64())
    ints_push(range, MAX64())
    mut root = 0 - 1
    mut checks = 0
    mut cost = 0
    mut v = m.blk.first[b]
    while v != m.blk.last[b] {
        let op = m.ins.op[v]
        if is_checked_step(op) {
            if m.ins.ty[v] != T_I64() { return false }
            mut x = m.ins.a[v]
            mut c = m.ins.b[v]
            if is_constant(m, x) && op != O_SSUBT() { x = m.ins.b[v] ; c = m.ins.a[v] }
            if !is_constant(m, c) || is_constant(m, x) || (fit_find(o, x) < 0 && root >= 0 && root != x) {
                // A sum of two values, or a second one of the first kind: whether it fits is seen in its result
                if op == O_SMULT() || o.roots.n >= 2 { return false }
                ints_push(o.roots, v)
                checks += 1
                cost += 3
                v = m.ins.nx[v]
                continue
            }
            let n = m.ins.x[c]
            if n > 1099511627776 || n < 0 - 1099511627776 { return false }
            mut k = 1
            mut d = 0
            let at = fit_find(o, x)
            if at >= 0 { k = o.list.d[at + 1] ; d = o.list.d[at + 2] } else if root < 0 || root == x { root = x } else { return false }
            if op == O_SADDT() { d += n } else if op == O_SSUBT() { d -= n } else { k *= n ; d *= n }
            // Small enough for the sums below, which are not checked here
            if k == 0 || k > 1048576 || k < 0 - 1048576 || d > 1099511627776 || d < 0 - 1099511627776 { return false }
            ints_push(o.list, v)
            ints_push(o.list, k)
            ints_push(o.list, d)
            fit_bounds(range, k, d)
            checks += 1
            cost += 1
        } else if op == O_CHK() && m.ins.nx[v] >= 0 {
            // It stays in the arm; whether it would fail is asked in front of it
            if o.roots.n >= 2 || !is_bool(m, m.ins.a[v]) { return false }
            ints_push(o.roots, m.ins.a[v])
            checks += 1
            cost += 1
        } else {
            let more = guess_cost(m, v)
            if more > 2 || op == O_LOAD() { return false }
            cost += more
        }
        v = m.ins.nx[v]
    }
    o.at = root
    return checks > 0 && checks <= 3 && cost <= 7 && range.d[0] <= range.d[1]
}

// Narrows the bounds of x to those with MIN <= k * x + d <= MAX. y = x or -x, so that MIN <= size * y + d <= MAX with size > 0. MAX = q * size + r, and
// d is small, so nothing here leaves the numbers, except for size 1, where one of the two sides holds for every y
fn fit_bounds(mut range: Ints, k: int, d: int) {
    let size = if k > 0 { k } else { 0 - k }
    if size > 1 || d >= 0 {
        let q = MAX64() / size
        let most = q + floor_div(MAX64() - q * size - d, size)
        if k > 0 { range.d[1] = min2(range.d[1], most) } else { range.d[0] = max2(range.d[0], 0 - most) }
    }
    if size > 1 || d <= 0 {
        let p = MIN64() / size
        let least = p + ceil_div(MIN64() - p * size - d, size)
        if k > 0 { range.d[0] = max2(range.d[0], least) } else if least != MIN64() { range.d[1] = min2(range.d[1], 0 - least) }
    }
}

// Copies of the instructions of arm b in front of `at`, its checked steps without their checks; o.fl.map tells what became of each value
fn fit_copy(mut m: Ir, mut o: Opt, b: int, at: int) {
    mut v = m.blk.first[b]
    while v != m.blk.last[b] {
        let next = m.ins.nx[v]
        if m.ins.op[v] != O_EXTENT() && m.ins.op[v] != O_CHK() {
            let c = copy_ins(m, v)
            let op = m.ins.op[v]
            if is_checked_step(op) {
                m.ins.op[c] = if op == O_SADDT() { O_ADD() } else if op == O_SSUBT() { O_SUB() } else { O_MUL() }
                m.ins.x[c] = 0
                m.ins.k[c] = 0
            }
            for i in irange(0, n_uses(m, c)) { set_use(m, c, i, mapped(m, o, b, use_at(m, c, i))) }
            ints_to(o.fl.map, m.ins.n, 0 - 1)
            o.fl.map.d[v] = c
            ins_link_before(m, c, at)
        }
        v = next
    }
}

// Did the sum or difference e, which was copied without its check, leave the numbers? Then its sign fits to none of its parts
fn fit_wraps(mut m: Ir, mut o: Opt, arm: int, e: int, t: int) -> int {
    let r = mapped(m, o, arm, e)
    let a = mapped(m, o, arm, m.ins.a[e])
    let b = mapped(m, o, arm, m.ins.b[e])
    let one = put_in(m, t, O_XOR(), T_I64(), r, a, 0, 0)
    let two = if m.ins.op[e] == O_SADDT() { put_in(m, t, O_XOR(), T_I64(), r, b, 0, 0) } else { put_in(m, t, O_XOR(), T_I64(), a, b, 0, 0) }
    let sign = put_in(m, t, O_AND(), T_I64(), one, two, 0, 0)
    return put_in(m, t, O_ICMP(), T_I32(), sign, put_number(m, t, T_I64(), 0), 0, C_LT() + (T_I64() << 8))
}

fn fit_block(mut m: Ir, mut o: Opt, b: int, mut range: Ints) {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() || o.g.depth.d[b] == 0 { return }
    let c = m.ins.a[t]
    let yes = m.ins.b[t]
    let no = m.ins.c[t]
    if yes == no || !is_bool(m, c) { return }
    // The arm with the checks, and the other side: an arm that cannot fail, or the join itself
    for turn in irange(0, 2) {
        let arm = if turn == 0 { yes } else { no }
        let other = if turn == 0 { no } else { yes }
        let join = arm_target(m, o, arm)
        if join < 0 || join == b || !has_phis(m, join) { continue }
        let straight = other == join
        if !straight && arm_target(m, o, other) != join { continue }
        if !fit_arm(m, o, arm, range) { continue }
        if !straight && arm_cost(m, other) > 3 { continue }
        let from = if straight { b } else { other }
        if !fit_phis(m, o, c, join, arm, from) { continue }
        fit_make(m, o, b, arm, other, join, turn == 0, range)
        return
    }
}

// Few selections, and none that makes the next load wait although a branch could be guessed (fl_select)
fn fit_phis(m: Ir, mut o: Opt, c: int, join: int, arm: int, from: int) -> bool {
    mut n = 0
    mut v = m.blk.first[join]
    while m.ins.op[v] == O_PHI() {
        let x = phi_on(m, v, arm)
        let y = phi_on(m, v, from)
        if x != y {
            n += 1
            if !coin(m, c, x, y) {
                users_want(o, m)
                if feeds_address(m, o, v, o.g.header.d[join] == join, 4) { return false }
            }
        }
        v = m.ins.nx[v]
    }
    return n > 0 && n <= 3
}

fn fit_make(mut m: Ir, mut o: Opt, b: int, arm: int, other: int, join: int, on_yes: bool, range: Ints) {
    let from = if other == join { b } else { other }
    let t = m.blk.last[b]
    let c = m.ins.a[t]
    ints_to(o.fl.map, m.ins.n, 0 - 1)
    if other != join { move_arm(m, o, other, t) }
    fit_copy(m, o, arm, t)
    // The value the steps begin with may be made in the arm itself
    let x = mapped(m, o, arm, o.at)
    mut v = m.blk.first[join]
    while m.ins.op[v] == O_PHI() {
        let p = mapped(m, o, arm, phi_on(m, v, arm))
        let q = phi_on(m, v, from)
        if p != q {
            let s = put_in(m, t, O_SELECT(), m.ins.ty[v], c, if on_yes { p } else { q }, 0, 0)
            m.ins.c[s] = if on_yes { q } else { p }
            mut e = m.ins.a[v]
            while m.pool.d[e] != from { e += 2 }
            m.pool.d[e + 1] = s
        }
        v = m.ins.nx[v]
    }
    // x outside of the bounds: one comparison, with a shift of the whole range when both ends count. Its size may need the 64th bit
    let lo = range.d[0]
    let hi = range.d[1]
    let wide = T_I64() << 8
    mut out = 0 - 1
    if lo == MIN64() && hi == MAX64() { out = 0 - 1 }
    else if lo == MIN64() { out = put_in(m, t, O_ICMP(), T_I32(), x, put_number(m, t, T_I64(), hi), 0, C_GT() + wide) }
    else if hi == MAX64() { out = put_in(m, t, O_ICMP(), T_I32(), x, put_number(m, t, T_I64(), lo), 0, C_LT() + wide) }
    else {
        let z = put_in(m, t, O_SUB(), T_I64(), x, put_number(m, t, T_I64(), lo), 0, 0)
        out = put_in(m, t, O_ICMP(), T_I32(), z, put_number(m, t, T_I64(), fold_bin(O_SUB(), T_I64(), hi, lo)), 0, C_UGT() + wide)
    }
    // A condition that would fail lies outside as well
    for e1 in irange(0, o.roots.n) {
        let e = o.roots.d[e1]
        let no = if is_checked_step(m.ins.op[e]) { fit_wraps(m, o, arm, e, t) } else { put_in(m, t, O_XOR(), T_I32(), mapped(m, o, arm, e), put_number(m, t, T_I32(), 1), 0, 0) }
        out = if out < 0 { no } else { put_in(m, t, O_OR(), T_I32(), out, no, 0, 0) }
    }
    let runs = if on_yes { c } else { put_in(m, t, O_XOR(), T_I32(), c, put_number(m, t, T_I32(), 1), 0, 0) }
    let bad = put_in(m, t, O_AND(), T_I32(), runs, out, 0, 0)
    // The arm is only entered when one of its checks fails, so it ends there
    fl_drop_edge(m, o, arm, join)
    let u = m.blk.last[arm]
    m.ins.op[u] = O_UNREACH()
    m.ins.a[u] = 0 - 1
    m.ins.b[u] = 0 - 1
    m.ins.a[t] = bad
    m.ins.b[t] = arm
    m.ins.c[t] = other
    o.fl.listed = false
    o.changed += 1
}

fn fits(mut m: Ir, mut o: Opt) -> bool {
    let start = o.changed
    fl_count(o, m)
    count_uses(m, o)
    o.fl.listed = false
    mut range = ints_new(4)
    mut i = o.g.order.n - 1
    while i >= 0 {
        let b = o.g.order.d[i]
        if m.blk.first[b] >= 0 { fit_block(m, o, b, range) }
        i -= 1
    }
    return o.changed != start
}
