// Ranges of integers in a kernel. gpu_narrow.r uses them: 64-bit arithmetic becomes 32-bit where the values fit, and
// checks that cannot fail leave.
//
//   mut r = gpu_range_new()
//   gpu_range(r, k, m, addresses, level, rounds)      after gpu_tidy; bounds of every value
//   gpu_narrow(r, k, m)                       changes the kernel; r.rows, r.count = what the launch has to test
//
// 64-bit indices cost a factor of 2.8 in a matrix product on an M4, a check in the inner loop a factor of 2.4. Most sizes
// are known only when the kernel is launched, so a bound here is not a number but a node: a small expression over the
// sizes of the grid and the numbers in the environment. What is decided with nodes holds if some conditions hold, and
// these conditions are the program in r.rows, which the launcher evaluates before every launch:
//
//   level 0   nothing is assumed, the program has no condition. Always right
//   level 1   indices fit into 32 bits, sums and products do not overflow; index checks stay
//   level 2   index checks whose outcome the sizes decide are gone as well
//
// If the program of level 2 fails, the launcher tries the kernel of level 1, then that of level 0. So a failing check is
// always reported by a kernel that contains it, with the exact round.
//
// Row of the program, 16 bytes, little endian: u16 op, u16 a, u16 b, u16 0, i64 x. a and b are numbers of earlier rows.
// Every row gives a 64-bit signed number. If it cannot (overflow, division by less than 1, a condition that does not
// hold), the program fails. gpu_rows_hold below evaluates it.
//
//   1 const x             2 size x: nx, ny or nz         3 env: number at offset x, a = format (u8 i8 u16 i16 u32 i32 i64 = 0..6)
//   4 a + b               5 a - b                        6 a * b
//   7 a / b, b >= 1, towards zero                        8 a >> x
//   9 min(a, b)          10 max(a, b)                   11 if a == b then a - 1 else a      12 if a == b then a + 1 else a
//  13 condition a <= b   14 condition a < b
//  16 always the last row: a = operations of a round, x = 1 when that is only a guess, because some loop has no limit
//
// addresses: offsets in the environment that hold addresses; what is loaded there is never a number.
// rounds: how many rounds of loops a thread may run. r.need.d[header] = 1 for the loops that have to count them, because
// nothing bounds them before the launch.
// A loop is understood when its counter moves by constant steps and a comparison bounds it.

fn GN_CONST() -> int { return 1 }
fn GN_SIZE() -> int { return 2 }
fn GN_ENV() -> int { return 3 }
fn GN_ADD() -> int { return 4 }
fn GN_SUB() -> int { return 5 }
fn GN_MUL() -> int { return 6 }
fn GN_DIV() -> int { return 7 }
fn GN_SAR() -> int { return 8 }
fn GN_MIN() -> int { return 9 }
fn GN_MAX() -> int { return 10 }
fn GN_BELOW() -> int { return 11 }
fn GN_ABOVE() -> int { return 12 }
fn GN_LE() -> int { return 13 }
fn GN_LT() -> int { return 14 }
fn GN_BOTH() -> int { return 15 }       // two conditions; only here, the program lists them one by one
fn GN_COST() -> int { return 16 }

fn GN_MAX_ROWS() -> int { return 2000 }
fn GN_BIG() -> int { return 2147483648 }
fn GN_LOW() -> int { return 1 << 63 }
fn GN_HIGH() -> int { return 9223372036854775807 }

// Results of a condition that needs no row
fn GN_TRUE() -> int { return 0 - 1 }
fn GN_NEVER() -> int { return 0 - 2 }

// least, most: numbers between which the node lies at every launch; sure: it can always be computed
struct GpuNodes { op: Ints, a: Ints, b: Ints, x: Ints, least: Ints, most: Ints, sure: Ints, slots: i64_buf }

// Bounds of a value: the nodes of the lowest and highest number and the condition under which they hold; -1 = none
struct GpuBounds { lo: Ints, hi: Ints, on: Ints }

// Result of gr_step: a value moves by from..to under the condition on; fuel = how much more may be looked at
struct GpuStep { from: int, to: int, on: int, fuel: int }

struct GpuRange {
    level: int, last: int,              // last pass: checks are decided
    n: GpuNodes,
    v: GpuBounds,                       // where the walk stands: narrower inside a branch
    d: GpuBounds,                       // at the definition: true wherever the value exists
    e: GpuBounds, seen: Ints,           // phis: over the edges that lead forward
    l: GpuBounds, back: Ints,           // phis of loops: over the edges that lead back, from the pass before
    journal: Ints,                      // value and its three bounds before they were narrowed
    less: Ints,                         // pairs i < n that hold here
    marks: Ints,                        // block position to the ends of journal and less behind the block
    must: Ints,                         // conditions of the launch
    gone: Ints,                         // 1 = check that cannot fail, 2 = load of an address
    sign: Ints,                         // checks of an index: 1 = the length is not negative, 2 = the index is not
    need: Ints, turns: Ints, step: Ints,        // loops: header must count its rounds; their highest number; steps of a phi
    sure: Ints,                         // a phi of a loop whose bounds are complete
    calm: Ints,                         // an operation that does not overflow: condition + 2; 0 = nobody knows
    way: Ints, want: Ints, how: Ints, twin: Ints, phis: Ints, todo: Ints,       // gpu_narrow.r
    env: int,                           // the parameter with the address of the environment
    s: GpuStep,
    rows: Bytes, count: int,            // the program of the launch
    cost: int, open: int                // operations of a round; 1 = some loop has no limit
}

fn gpu_bounds_new() -> GpuBounds { return GpuBounds { lo: ints_new(256), hi: ints_new(256), on: ints_new(256) } }

fn gpu_range_new() -> GpuRange {
    return GpuRange {
        level: 0, last: 0,
        n: GpuNodes { op: ints_new(64), a: ints_new(64), b: ints_new(64), x: ints_new(64), least: ints_new(64), most: ints_new(64), sure: ints_new(64), slots: i64_buf(8192) },
        v: gpu_bounds_new(), d: gpu_bounds_new(), e: gpu_bounds_new(), seen: ints_new(256), l: gpu_bounds_new(), back: ints_new(256),
        journal: ints_new(256), less: ints_new(64), marks: ints_new(64), must: ints_new(64), gone: ints_new(256), calm: ints_new(256),
        sign: ints_new(256), need: ints_new(64), turns: ints_new(64), step: ints_new(256), sure: ints_new(256),
        way: ints_new(256), want: ints_new(256), how: ints_new(256), twin: ints_new(256), phis: ints_new(64), todo: ints_new(256),
        env: 0 - 1, s: GpuStep { from: 0, to: 0, on: 0, fuel: 0 }, rows: bytes_new(256), count: 0, cost: 0 - 1, open: 0
    }
}

fn gb_fill(mut t: GpuBounds, n: int) {
    ints_fill(t.lo, n, 0 - 1)
    ints_fill(t.hi, n, 0 - 1)
    ints_fill(t.on, n, 0 - 1)
}
fn gb_put(mut t: GpuBounds, v: int, lo: int, hi: int, on: int) {
    t.lo.d[v] = lo
    t.hi.d[v] = hi
    t.on.d[v] = on
}

// ---- nodes ---------------------------------------------------------------------------------------------------------------
fn gn_reset(mut n: GpuNodes) {
    n.op.n = 0
    n.a.n = 0
    n.b.n = 0
    n.x.n = 0
    n.least.n = 0
    n.most.n = 0
    n.sure.n = 0
    mut i = 0
    while i < len(n.slots) {
        n.slots[i] = 0
        i += 1
    }
}

fn gn_adds(a: int, b: int) -> bool { return ((a ^ (a + b)) & (b ^ (a + b))) >= 0 }
fn gn_muls(a: int, b: int) -> bool {
    if a == 0 || b == 0 { return true }
    if a == 0 - 1 { return b != GN_LOW() }
    if b == 0 - 1 { return a != GN_LOW() }
    return (a * b) / b == a
}
// The sum or the product, or the end of the numbers on its side
fn gn_near(a: int, b: int) -> int {
    if gn_adds(a, b) { return a + b }
    return if a < 0 { GN_LOW() } else { GN_HIGH() }
}
fn gn_times(a: int, b: int) -> int {
    if gn_muls(a, b) { return a * b }
    return if (a < 0) == (b < 0) { GN_HIGH() } else { GN_LOW() }
}

// An existing row or a new one, -1 when the table is full: then there are no more bounds, and the kernel stays right without
fn gn_row(mut n: GpuNodes, op: int, a: int, b: int, x: int) -> int {
    let h = ((op * 31 + a) * 1000003 + b * 8191 + x * 131) ^ (x >> 21)
    mut p = (h ^ (h >> 17)) & 8191
    while n.slots[p] != 0 {
        let at = n.slots[p] - 1
        if n.op.d[at] == op && n.a.d[at] == a && n.b.d[at] == b && n.x.d[at] == x { return at }
        p = (p + 1) & 8191
    }
    if n.op.n >= 6000 { return 0 - 1 }
    n.slots[p] = n.op.n + 1
    ints_push(n.a, a)
    ints_push(n.b, b)
    ints_push(n.x, x)
    gn_limits(n, op, a, b, x)
    return ints_push(n.op, op)
}

fn gn_limits(mut n: GpuNodes, op: int, a: int, b: int, x: int) {
    mut lo = GN_LOW()
    mut hi = GN_HIGH()
    mut sure = 1
    if op == GN_CONST() {
        lo = x
        hi = x
    } else if op == GN_SIZE() {
        lo = 1
        hi = GN_BIG() - 1
    } else if op == GN_ENV() {
        if a < M_I64() {
            let bits = 8 << (a >> 1)
            lo = if (a & 1) == 0 { 0 } else { 0 - (1 << (bits - 1)) }
            hi = (1 << (bits - (a & 1))) - 1
        }
    } else if op < GN_LE() {
        let la = n.least.d[a]
        let ha = n.most.d[a]
        let lb = if op == GN_SAR() { 0 } else { n.least.d[b] }
        let hb = if op == GN_SAR() { 0 } else { n.most.d[b] }
        sure = n.sure.d[a] & (if op == GN_SAR() { 1 } else { n.sure.d[b] })
        if op == GN_ADD() {
            lo = gn_near(la, lb)
            hi = gn_near(ha, hb)
            sure = sure & b2i(gn_adds(la, lb) && gn_adds(ha, hb))
        } else if op == GN_SUB() {
            lo = if hb == GN_LOW() { GN_LOW() } else { gn_near(la, 0 - hb) }
            hi = if lb == GN_LOW() { GN_HIGH() } else { gn_near(ha, 0 - lb) }
            sure = sure & b2i(lb != GN_LOW() && hb != GN_LOW() && gn_adds(la, 0 - max2(hb, 1 - GN_HIGH())) && gn_adds(ha, 0 - max2(lb, 1 - GN_HIGH())))
        } else if op == GN_MUL() {
            lo = min2(min2(gn_times(la, lb), gn_times(la, hb)), min2(gn_times(ha, lb), gn_times(ha, hb)))
            hi = max2(max2(gn_times(la, lb), gn_times(la, hb)), max2(gn_times(ha, lb), gn_times(ha, hb)))
            sure = sure & b2i(gn_muls(la, lb) && gn_muls(la, hb) && gn_muls(ha, lb) && gn_muls(ha, hb))
        } else if op == GN_DIV() {
            lo = min2(la, 0)
            hi = max2(ha, 0)
            sure = sure & b2i(lb >= 1)
        } else if op == GN_SAR() {
            lo = la >> x
            hi = ha >> x
        } else if op == GN_MIN() {
            lo = min2(la, lb)
            hi = min2(ha, hb)
        } else if op == GN_MAX() {
            lo = max2(la, lb)
            hi = max2(ha, hb)
        } else if op == GN_BELOW() {
            lo = gn_near(la, 0 - 1)
            hi = ha
            sure = sure & b2i(la != GN_LOW())
        } else {
            lo = la
            hi = gn_near(ha, 1)
            sure = sure & b2i(ha != GN_HIGH())
        }
    } else {
        lo = 0
        hi = 0
        sure = 0
    }
    ints_push(n.least, lo)
    ints_push(n.most, hi)
    ints_push(n.sure, sure)
}

fn gn_const(mut n: GpuNodes, x: int) -> int { return gn_row(n, GN_CONST(), 0, 0, x) }
fn gn_is(n: GpuNodes, a: int) -> bool { return a >= 0 && n.op.d[max2(a, 0)] == GN_CONST() }
// Numbers between which a bound lies; nothing is known of a missing one
fn gn_least(n: GpuNodes, a: int) -> int { if a < 0 { return GN_LOW() } ; return n.least.d[a] }
fn gn_most(n: GpuNodes, a: int) -> int { if a < 0 { return GN_HIGH() } ; return n.most.d[a] }

// a + c for a number c
fn gn_plus(mut n: GpuNodes, a: int, c: int) -> int {
    if a < 0 || c == 0 { return a }
    if gn_is(n, a) {
        if !gn_adds(n.x.d[a], c) { return 0 - 1 }
        return gn_const(n, n.x.d[a] + c)
    }
    // (y + d) + c = y + (d + c), if the launch can compute y + d as well
    if n.op.d[a] == GN_ADD() && gn_is(n, n.b.d[a]) && n.sure.d[a] != 0 {
        let d = n.x.d[n.b.d[a]]
        if gn_adds(d, c) { return gn_plus(n, n.a.d[a], d + c) }
    }
    let cn = gn_const(n, c)
    if cn < 0 { return 0 - 1 }
    return gn_row(n, GN_ADD(), a, cn, 0)
}

fn gn_add(mut n: GpuNodes, a: int, b: int) -> int {
    if a < 0 || b < 0 { return 0 - 1 }
    if gn_is(n, b) { return gn_plus(n, a, n.x.d[b]) }
    if gn_is(n, a) { return gn_plus(n, b, n.x.d[a]) }
    return gn_row(n, GN_ADD(), min2(a, b), max2(a, b), 0)
}

fn gn_sub(mut n: GpuNodes, a: int, b: int) -> int {
    if a < 0 || b < 0 { return 0 - 1 }
    if gn_is(n, b) {
        if n.x.d[b] != GN_LOW() { return gn_plus(n, a, 0 - n.x.d[b]) }
    }
    return gn_row(n, GN_SUB(), a, b, 0)
}

fn gn_mul(mut n: GpuNodes, a: int, b: int) -> int {
    if a < 0 || b < 0 { return 0 - 1 }
    if gn_is(n, a) && !gn_is(n, b) { return gn_mul(n, b, a) }
    if gn_is(n, b) {
        let c = n.x.d[b]
        if c == 0 { return b }
        if c == 1 { return a }
        if gn_is(n, a) {
            if !gn_muls(n.x.d[a], c) { return 0 - 1 }
            return gn_const(n, n.x.d[a] * c)
        }
        return gn_row(n, GN_MUL(), a, b, 0)
    }
    return gn_row(n, GN_MUL(), min2(a, b), max2(a, b), 0)
}

// Towards zero; b is at least 1, which a condition says when it is not a number
fn gn_div(mut n: GpuNodes, a: int, b: int) -> int {
    if a < 0 || b < 0 { return 0 - 1 }
    if gn_is(n, b) {
        if n.x.d[b] == 1 { return a }
        if n.x.d[b] < 1 { return 0 - 1 }
        if gn_is(n, a) { return gn_const(n, n.x.d[a] / n.x.d[b]) }
    }
    return gn_row(n, GN_DIV(), a, b, 0)
}

fn gn_sar(mut n: GpuNodes, a: int, c: int) -> int {
    if a < 0 || c == 0 { return a }
    if gn_is(n, a) { return gn_const(n, n.x.d[a] >> c) }
    return gn_row(n, GN_SAR(), a, 0, c)
}

// Smaller (op = GN_MIN) or larger one of two nodes that both exist
fn gn_pick(mut n: GpuNodes, op: int, a: int, b: int) -> int {
    if a == b { return a }
    // One of them never matters
    if n.most.d[a] <= n.least.d[b] { return if op == GN_MIN() { a } else { b } }
    if n.most.d[b] <= n.least.d[a] { return if op == GN_MIN() { b } else { a } }
    // min(max(x, y), y) = y, max(min(x, y), y) = y
    let other = GN_MIN() + GN_MAX() - op
    if n.op.d[a] == other && (n.a.d[a] == b || n.b.d[a] == b) { return b }
    if n.op.d[b] == other && (n.a.d[b] == a || n.b.d[b] == a) { return a }
    return gn_row(n, op, min2(a, b), max2(a, b), 0)
}

// Bounds are narrowed: a missing one says nothing. low = the lower bound is meant
fn gn_narrow(mut n: GpuNodes, low: bool, a: int, b: int) -> int {
    if a < 0 { return b }
    if b < 0 { return a }
    return gn_pick(n, if low { GN_MAX() } else { GN_MIN() }, a, b)
}
// Two ranges meet: a missing bound stays missing
fn gn_widen(mut n: GpuNodes, low: bool, a: int, b: int) -> int {
    if a < 0 || b < 0 { return 0 - 1 }
    return gn_pick(n, if low { GN_MIN() } else { GN_MAX() }, a, b)
}

// ---- conditions -------------------------------------------------------------------------------------------------------------
fn gn_both(mut n: GpuNodes, a: int, b: int) -> int {
    if a == GN_NEVER() || b == GN_NEVER() { return GN_NEVER() }
    if a == GN_TRUE() || a == b { return b }
    if b == GN_TRUE() { return a }
    let c = gn_row(n, GN_BOTH(), min2(a, b), max2(a, b), 0)
    return if c < 0 { GN_NEVER() } else { c }
}

fn gn_cond(mut n: GpuNodes, op: int, a: int, b: int) -> int {
    if a < 0 || b < 0 { return GN_NEVER() }
    let equal = op == GN_LE()
    if n.most.d[a] < n.least.d[b] || (equal && (a == b || n.most.d[a] == n.least.d[b])) { return GN_TRUE() }
    if n.least.d[a] > n.most.d[b] || (!equal && (a == b || n.least.d[a] == n.most.d[b])) { return GN_NEVER() }
    let c = gn_row(n, op, a, b, 0)
    return if c < 0 { GN_NEVER() } else { c }
}

// A condition that asks only that the launch can compute the node
fn gn_exists(mut n: GpuNodes, a: int) -> int {
    if a < 0 { return GN_NEVER() }
    if n.sure.d[a] != 0 { return GN_TRUE() }
    let low = gn_const(n, GN_LOW())
    if low < 0 { return GN_NEVER() }
    let c = gn_row(n, GN_LE(), low, a, 0)
    return if c < 0 { GN_NEVER() } else { c }
}

// Can a decision rest on the condition? Without assumptions only what is always true counts
fn gr_may(r: GpuRange, c: int) -> bool { return c == GN_TRUE() || (c >= 0 && r.level > 0) }
fn gr_must(mut r: GpuRange, c: int) { if c >= 0 { ints_push(r.must, c) } }

// The condition under which a value with these bounds lies between two numbers
fn gr_between(mut r: GpuRange, lo: int, hi: int, on: int, least: int, most: int) -> int {
    let c1 = gn_cond(r.n, GN_LE(), gn_const(r.n, least), lo)
    let c2 = gn_cond(r.n, GN_LE(), hi, gn_const(r.n, most))
    return gn_both(r.n, on, gn_both(r.n, c1, c2))
}
// ... and is at least a number
fn gr_above(mut r: GpuRange, lo: int, on: int, least: int) -> int {
    let c = gn_cond(r.n, GN_LE(), gn_const(r.n, least), lo)
    return gn_both(r.n, on, if gr_may(r, c) { c } else { GN_NEVER() })
}

// ---- bounds of values ----------------------------------------------------------------------------------------------------------
fn gr_set(mut r: GpuRange, v: int, lo: int, hi: int, on: int) {
    if on == GN_NEVER() { gb_put(r.v, v, 0 - 1, 0 - 1, GN_TRUE()) } else { gb_put(r.v, v, lo, hi, if lo < 0 && hi < 0 { GN_TRUE() } else { on }) }
}
fn gr_numbers(mut r: GpuRange, v: int, lo: int, hi: int) { gb_put(r.v, v, gn_const(r.n, lo), gn_const(r.n, hi), GN_TRUE()) }

// Nothing is known but the type
fn gr_any(mut r: GpuRange, m: Ir, v: int) {
    if m.ins.ty[v] == T_I32() { gr_numbers(r, v, 0 - GN_BIG(), GN_BIG() - 1) } else { gb_put(r.v, v, 0 - 1, 0 - 1, GN_TRUE()) }
}

// The exact result of an operation has these bounds. It is the result if it fits the type
fn gr_exact(mut r: GpuRange, m: Ir, v: int, lo: int, hi: int, on: int) {
    mut c = on
    if m.ins.ty[v] == T_I32() { c = gr_between(r, lo, hi, on, 0 - GN_BIG(), GN_BIG() - 1) }
    c = gn_both(r.n, c, gn_both(r.n, gn_exists(r.n, lo), gn_exists(r.n, hi)))
    // One side alone says nothing, because the sum may wrap at the other one
    if !gr_may(r, c) {
        r.calm.d[v] = 0
        gr_any(r, m, v)
        return
    }
    r.calm.d[v] = c + 2
    gr_set(r, v, lo, hi, c)
}

// The same for an operation that traps when the result does not fit: whoever sees the value knows that it was exact
fn gr_checked(mut r: GpuRange, m: Ir, v: int, lo: int, hi: int, on: int) {
    let narrow = m.ins.ty[v] == T_I32()
    let a = if narrow { gn_narrow(r.n, true, lo, gn_const(r.n, 0 - GN_BIG())) } else { lo }
    let b = if narrow { gn_narrow(r.n, false, hi, gn_const(r.n, GN_BIG() - 1)) } else { hi }
    let c = gn_both(r.n, on, gn_both(r.n, if a < 0 { GN_TRUE() } else { gn_exists(r.n, a) }, if b < 0 { GN_TRUE() } else { gn_exists(r.n, b) }))
    if gr_may(r, c) { gr_set(r, v, a, b, c) } else { gr_any(r, m, v) }
    r.calm.d[v] = 1
}

fn gr_result(mut r: GpuRange, m: Ir, v: int, lo: int, hi: int, on: int) {
    if m.ins.op[v] >= O_SADDT() && m.ins.op[v] <= O_UMULT() { gr_checked(r, m, v, lo, hi, on) } else { gr_exact(r, m, v, lo, hi, on) }
}

fn gr_on(mut r: GpuRange, a: int, b: int) -> int { return gn_both(r.n, r.v.on.d[a], r.v.on.d[b]) }

// Is the operand one number? r.s.from holds it
fn gr_number(mut r: GpuRange, m: Ir, u: int) -> bool {
    if m.ins.op[u] == O_CONST() {
        r.s.from = gr_word(m, u)
        return true
    }
    let lo = r.v.lo.d[u]
    if lo < 0 || lo != r.v.hi.d[u] || r.v.on.d[u] >= 0 { return false }
    if !gn_is(r.n, lo) { return false }
    r.s.from = r.n.x.d[lo]
    return true
}

// The number of a constant: the text form may write the upper half of an i32 in any way
fn gr_word(m: Ir, v: int) -> int {
    let x = m.ins.x[v]
    if m.ins.ty[v] != T_I32() { return x }
    return ((x & 4294967295) ^ GN_BIG()) - GN_BIG()
}

fn gr_product(mut r: GpuRange, m: Ir, v: int, a: int, b: int) {
    if gr_number(r, m, a) && !gr_number(r, m, b) {
        gr_product(r, m, v, b, a)
        return
    }
    let al = r.v.lo.d[a]
    let ah = r.v.hi.d[a]
    if gr_number(r, m, b) {
        // Factors this large belong to hash functions, whose products are meant to wrap
        let c = r.s.from
        if c <= 0 - GN_BIG() || c >= GN_BIG() || al < 0 || ah < 0 {
            gr_result(r, m, v, 0 - 1, 0 - 1, GN_TRUE())
            return
        }
        let cn = gn_const(r.n, c)
        let x = gn_mul(r.n, al, cn)
        let y = gn_mul(r.n, ah, cn)
        gr_result(r, m, v, if c < 0 { y } else { x }, if c < 0 { x } else { y }, r.v.on.d[a])
        return
    }
    let bl = r.v.lo.d[b]
    let bh = r.v.hi.d[b]
    mut on = gr_on(r, a, b)
    if gn_is(r.n, al) && gn_is(r.n, ah) && gn_is(r.n, bl) && gn_is(r.n, bh) {
        // Numbers of any sign, for example of bytes
        let p = gn_mul(r.n, al, bl)
        let q = gn_mul(r.n, al, bh)
        let s = gn_mul(r.n, ah, bl)
        let t = gn_mul(r.n, ah, bh)
        gr_result(r, m, v, gn_widen(r.n, true, gn_widen(r.n, true, p, q), gn_widen(r.n, true, s, t)), gn_widen(r.n, false, gn_widen(r.n, false, p, q), gn_widen(r.n, false, s, t)), on)
        return
    }
    // Sizes are not negative
    on = gr_above(r, al, on, 0)
    on = gr_above(r, bl, on, 0)
    if on == GN_NEVER() { gr_result(r, m, v, 0 - 1, 0 - 1, GN_TRUE()) } else { gr_result(r, m, v, gn_mul(r.n, al, bl), gn_mul(r.n, ah, bh), on) }
}

fn gr_quotient(mut r: GpuRange, m: Ir, v: int, a: int, b: int) {
    let al = r.v.lo.d[a]
    let ah = r.v.hi.d[a]
    let bl = r.v.lo.d[b]
    if gr_number(r, m, b) {
        if r.s.from >= 1 {
            let c = gn_const(r.n, r.s.from)
            gr_set(r, v, gn_div(r.n, al, c), gn_div(r.n, ah, c), r.v.on.d[a])
            return
        }
    }
    let on = gr_above(r, bl, gr_above(r, al, gr_on(r, a, b), 0), 1)
    if on == GN_NEVER() || ah < 0 { gr_any(r, m, v) } else { gr_set(r, v, gn_const(r.n, 0), gn_div(r.n, ah, bl), on) }
}

fn gr_remainder(mut r: GpuRange, m: Ir, v: int, a: int, b: int, unsigned: bool) {
    let bh = r.v.hi.d[b]
    let on = gr_above(r, r.v.lo.d[b], r.v.on.d[b], 1)
    if on == GN_NEVER() || bh < 0 {
        gr_any(r, m, v)
        return
    }
    let most = gn_plus(r.n, bh, 0 - 1)
    // The sign of the dividend decides on the lower bound
    let on2 = gr_above(r, r.v.lo.d[a], gn_both(r.n, on, r.v.on.d[a]), 0)
    if on2 != GN_NEVER() {
        gr_set(r, v, gn_const(r.n, 0), gn_narrow(r.n, false, r.v.hi.d[a], most), on2)
    } else if unsigned {
        gr_any(r, m, v)
    } else {
        gr_set(r, v, gn_sub(r.n, gn_const(r.n, 0), most), most, on)
    }
}

// Masks, shifts by a number
fn gr_bits(mut r: GpuRange, m: Ir, v: int, op: int, a: int, b: int) {
    let w = if m.ins.ty[v] == T_I32() { 32 } else { 64 }
    let al = r.v.lo.d[a]
    let ah = r.v.hi.d[a]
    gr_any(r, m, v)
    if op == O_AND() {
        // x & y is between 0 and y when y is not negative
        let zero = gn_const(r.n, 0)
        let bh = r.v.hi.d[b]
        if gn_least(r.n, r.v.lo.d[b]) >= 0 {
            if gn_least(r.n, al) >= 0 { gr_set(r, v, zero, gn_narrow(r.n, false, ah, bh), gr_on(r, a, b)) } else { gr_set(r, v, zero, bh, r.v.on.d[b]) }
        } else if gn_least(r.n, al) >= 0 {
            gr_set(r, v, zero, ah, r.v.on.d[a])
        }
        return
    }
    if op == O_OR() || op == O_XOR() {
        let most = max2(gn_most(r.n, ah), gn_most(r.n, r.v.hi.d[b]))
        if gn_least(r.n, al) >= 0 && gn_least(r.n, r.v.lo.d[b]) >= 0 && most < (1 << 40) {
            mut ones = 1
            while ones <= most { ones = ones * 2 }
            gr_set(r, v, gn_const(r.n, 0), gn_const(r.n, ones - 1), gr_on(r, a, b))
        }
        return
    }
    if !gr_number(r, m, b) {
        if op != O_SHL() && gn_least(r.n, al) >= 0 { gr_set(r, v, gn_const(r.n, 0), ah, r.v.on.d[a]) }
        return
    }
    let c = r.s.from & (w - 1)
    if op == O_SHL() {
        if c < 31 && al >= 0 && ah >= 0 {
            let f = gn_const(r.n, 1 << c)
            gr_exact(r, m, v, gn_mul(r.n, al, f), gn_mul(r.n, ah, f), r.v.on.d[a])
        }
        return
    }
    if op == O_SAR() || gn_least(r.n, al) >= 0 {
        if al >= 0 && ah >= 0 { gr_set(r, v, gn_sar(r.n, al, c), gn_sar(r.n, ah, c), r.v.on.d[a]) }
    } else if c > 0 {
        gr_numbers(r, v, 0, (1 << (w - c)) - 1)
    }
}

fn gr_extremum(mut r: GpuRange, m: Ir, v: int, op: int, a: int, b: int) {
    let lower = op == O_SMIN() || op == O_UMIN()
    let al = r.v.lo.d[a]
    let bl = r.v.lo.d[b]
    let on = gr_on(r, a, b)
    if op >= O_UMIN() && (gn_least(r.n, al) < 0 || gn_least(r.n, bl) < 0) {
        gr_any(r, m, v)
        return
    }
    // The result is below both and one of them, or above both and one of them
    if lower {
        gr_set(r, v, gn_widen(r.n, true, al, bl), gn_narrow(r.n, false, r.v.hi.d[a], r.v.hi.d[b]), on)
    } else {
        gr_set(r, v, gn_narrow(r.n, true, al, bl), gn_widen(r.n, false, r.v.hi.d[a], r.v.hi.d[b]), on)
    }
}

fn gr_load(mut r: GpuRange, m: Ir, v: int) {
    let f = m.ins.k[v] & 15
    if f == M_U8() { gr_numbers(r, v, 0, 255) }
    else if f == M_I8() { gr_numbers(r, v, 0 - 128, 127) }
    else if f == M_U16() { gr_numbers(r, v, 0, 65535) }
    else if f == M_I16() { gr_numbers(r, v, 0 - 32768, 32767) }
    else if f == M_U32() && m.ins.ty[v] == T_I64() { gr_numbers(r, v, 0, 4294967295) }
    else if f == M_I32() { gr_numbers(r, v, 0 - GN_BIG(), GN_BIG() - 1) }
    else { gr_any(r, m, v) }
    if r.level == 0 || r.gone.d[v] == 2 { return }
    if m.ins.ty[v] == T_I32() && f == M_U32() { return }
    let at = gpu_env_place(m, r.env, v)
    if at < 0 { return }
    let node = gn_row(r.n, GN_ENV(), f, 0, at)
    if node >= 0 { gr_set(r, v, node, node, GN_TRUE()) }
}

// Offset in the environment that a load reads, -1 = it reads something else or not always the same place
fn gpu_env_place(m: Ir, env: int, v: int) -> int {
    if m.ins.b[v] >= 0 || env < 0 { return 0 - 1 }
    mut at = m.ins.x[v]
    mut p = m.ins.a[v]
    while m.ins.op[p] == O_ADD() {
        let b = m.ins.b[p]
        if m.ins.op[b] != O_CONST() { return 0 - 1 }
        at += m.ins.x[b]
        p = m.ins.a[p]
    }
    if p != env || at < 0 || at > 65536 { return 0 - 1 }
    return at
}

fn gr_unary(mut r: GpuRange, m: Ir, v: int, op: int, a: int) {
    let w = if m.ins.ty[a] == T_I32() { 32 } else { 64 }
    let lo = r.v.lo.d[a]
    let hi = r.v.hi.d[a]
    let on = r.v.on.d[a]
    if op == O_CLZ() || op == O_CTZ() || op == O_POPCNT() { gr_numbers(r, v, 0, w) }
    else if op == O_SEXT8() || op == O_SEXT16() || op == O_ZEXT8() || op == O_ZEXT16() {
        let bits = if op == O_SEXT8() || op == O_ZEXT8() { 8 } else { 16 }
        if op <= O_SEXT16() { gr_numbers(r, v, 0 - (1 << (bits - 1)), (1 << (bits - 1)) - 1) } else { gr_numbers(r, v, 0, (1 << bits) - 1) }
        // Nothing is cut off
        if gn_least(r.n, r.v.lo.d[v]) <= gn_least(r.n, lo) && gn_most(r.n, r.v.hi.d[v]) >= gn_most(r.n, hi) { gr_set(r, v, lo, hi, on) }
    }
    else if op == O_SEXT() { gr_set(r, v, lo, hi, on) }
    else if op == O_ZEXT() {
        if gn_least(r.n, lo) >= 0 { gr_set(r, v, lo, hi, on) } else { gr_numbers(r, v, 0, 4294967295) }
    } else if op == O_TRUNC() {
        // The value is kept when it fits, which the launch can check
        let c = gr_between(r, lo, hi, on, 0 - GN_BIG(), GN_BIG() - 1)
        if gr_may(r, c) { gr_set(r, v, lo, hi, c) } else { gr_any(r, m, v) }
    } else if op == O_NEG() || op == O_NOT() {
        let from = gn_const(r.n, if op == O_NEG() { 0 } else { 0 - 1 })
        gr_exact(r, m, v, gn_sub(r.n, from, hi), gn_sub(r.n, from, lo), on)
    } else if op == O_ABS() && gn_least(r.n, lo) >= 0 { gr_set(r, v, lo, hi, on) }
    else { gr_any(r, m, v) }
}

// Sums; the unsigned forms only of numbers that are not negative, for which both meanings agree
fn gr_sum(mut r: GpuRange, m: Ir, v: int, op: int, a: int, b: int) {
    if op == O_UADDT() || op == O_USUBT() {
        if gn_least(r.n, r.v.lo.d[a]) < 0 || gn_least(r.n, r.v.lo.d[b]) < 0 {
            gr_any(r, m, v)
            r.calm.d[v] = 0
            return
        }
    }
    let on = gr_on(r, a, b)
    if op == O_ADD() || op == O_SADDT() || op == O_UADDT() {
        gr_result(r, m, v, gn_add(r.n, r.v.lo.d[a], r.v.lo.d[b]), gn_add(r.n, r.v.hi.d[a], r.v.hi.d[b]), on)
        return
    }
    mut lo = gn_sub(r.n, r.v.lo.d[a], r.v.hi.d[b])
    if op == O_USUBT() { lo = gn_narrow(r.n, true, lo, gn_const(r.n, 0)) }
    gr_result(r, m, v, lo, gn_sub(r.n, r.v.hi.d[a], r.v.lo.d[b]), on)
}

fn gr_choice(mut r: GpuRange, m: Ir, v: int) {
    let c = m.ins.a[v]
    let a = m.ins.b[v]
    let b = m.ins.c[v]
    // Each side sees the condition that selects it
    let at = r.journal.n
    let pairs = r.less.n
    gr_fact(r, m, c, true, 6)
    let lo = r.v.lo.d[a]
    let hi = r.v.hi.d[a]
    let on = r.v.on.d[a]
    gr_undo(r, at)
    gr_fact(r, m, c, false, 6)
    let lo2 = r.v.lo.d[b]
    let hi2 = r.v.hi.d[b]
    let on2 = r.v.on.d[b]
    gr_undo(r, at)
    r.less.n = pairs
    gr_set(r, v, gn_widen(r.n, true, lo, lo2), gn_widen(r.n, false, hi, hi2), gn_both(r.n, on, on2))
}

// Bounds of a value from those of its operands
fn gr_value(mut r: GpuRange, m: Ir, v: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op == O_CONST() {
        let x = gr_word(m, v)
        gr_numbers(r, v, x, x)
    } else if op == O_PARAM() {
        gr_any(r, m, v)
        if m.ins.x[v] < 3 && m.ins.ty[v] == T_I64() {
            gr_numbers(r, v, 0, GN_BIG() - 2)
            if r.level > 0 { gr_set(r, v, gn_const(r.n, 0), gn_plus(r.n, gn_row(r.n, GN_SIZE(), 0, 0, m.ins.x[v]), 0 - 1), GN_TRUE()) }
        }
    }
    else if op == O_ADD() || op == O_SUB() || op == O_SADDT() || op == O_SSUBT() || op == O_UADDT() || op == O_USUBT() { gr_sum(r, m, v, op, a, b) }
    else if op == O_MUL() || op == O_SMULT() { gr_product(r, m, v, a, b) }
    else if op == O_UMULT() && gn_least(r.n, r.v.lo.d[a]) >= 0 && gn_least(r.n, r.v.lo.d[b]) >= 0 { gr_product(r, m, v, a, b) }
    else if op >= O_AND() && op <= O_SAR() { gr_bits(r, m, v, op, a, b) }
    else if op == O_SDIV() { gr_quotient(r, m, v, a, b) }
    else if op == O_SREM() || op == O_UREM() { gr_remainder(r, m, v, a, b, op == O_UREM()) }
    else if op == O_UDIV() && gn_least(r.n, r.v.lo.d[a]) >= 0 && gn_least(r.n, r.v.lo.d[b]) >= 0 { gr_quotient(r, m, v, a, b) }
    else if op >= O_SMIN() && op <= O_UMAX() { gr_extremum(r, m, v, op, a, b) }
    else if op >= O_NEG() && op <= O_TRUNC() { gr_unary(r, m, v, op, a) }
    else if op == O_ICMP() || op == O_FCMP() { gr_numbers(r, v, 0, 1) }
    else if op == O_SELECT() { gr_choice(r, m, v) }
    else if op == O_LOAD() { gr_load(r, m, v) }
    else { gr_any(r, m, v) }
}

// ---- facts ----------------------------------------------------------------------------------------------------------------------
fn gr_note(mut r: GpuRange, v: int) {
    ints_push(r.journal, v)
    ints_push(r.journal, r.v.lo.d[v])
    ints_push(r.journal, r.v.hi.d[v])
    ints_push(r.journal, r.v.on.d[v])
}

fn gr_undo(mut r: GpuRange, to: int) {
    while r.journal.n > to {
        let at = r.journal.n - 4
        gb_put(r.v, r.journal.d[at], r.journal.d[at + 1], r.journal.d[at + 2], r.journal.d[at + 3])
        r.journal.n = at
    }
}

// One bound of a value gets narrower from here on
fn gr_tighten(mut r: GpuRange, v: int, low: bool, to: int, on: int) {
    if to < 0 || on == GN_NEVER() { return }
    // A single number cannot get narrower
    if r.v.lo.d[v] == r.v.hi.d[v] && gn_is(r.n, r.v.lo.d[v]) { return }
    let old = if low { r.v.lo.d[v] } else { r.v.hi.d[v] }
    let fresh = gn_narrow(r.n, low, old, to)
    if fresh < 0 || fresh == old { return }
    gr_note(r, v)
    if low { r.v.lo.d[v] = fresh } else { r.v.hi.d[v] = fresh }
    r.v.on.d[v] = gn_both(r.n, r.v.on.d[v], on)
}

// a < b (or a <= b when `equal`) holds from here on
fn gr_smaller(mut r: GpuRange, a: int, b: int, equal: bool) {
    let one = b2i(!equal)
    let hi = gn_plus(r.n, r.v.hi.d[b], 0 - one)
    let lo = gn_plus(r.n, r.v.lo.d[a], one)
    let on = gr_on(r, a, b)
    if !equal {
        ints_push(r.less, a)
        ints_push(r.less, b)
    }
    gr_tighten(r, a, false, hi, on)
    gr_tighten(r, b, true, lo, on)
}

// a != b helps when b is one number and a stands at it
fn gr_differs(mut r: GpuRange, a: int, b: int) {
    let n = r.v.lo.d[b]
    if n < 0 || n != r.v.hi.d[b] { return }
    let lo = r.v.lo.d[a]
    let hi = r.v.hi.d[a]
    let on = gr_on(r, a, b)
    if on == GN_NEVER() { return }
    let same_lo = gn_is(r.n, n) && gn_is(r.n, lo)
    let same_hi = gn_is(r.n, n) && gn_is(r.n, hi)
    let newlo = if lo < 0 { lo } else if same_lo { if lo == n { gn_plus(r.n, lo, 1) } else { lo } } else { gn_row(r.n, GN_ABOVE(), lo, n, 0) }
    let newhi = if hi < 0 { hi } else if same_hi { if hi == n { gn_plus(r.n, hi, 0 - 1) } else { hi } } else { gn_row(r.n, GN_BELOW(), hi, n, 0) }
    if (newlo == lo && newhi == hi) || (newlo < 0 && newhi < 0) { return }
    gr_note(r, a)
    gb_put(r.v, a, if newlo < 0 { lo } else { newlo }, if newhi < 0 { hi } else { newhi }, on)
}

// p is below q (or equal) as unsigned numbers. If q is not negative, p is not either and the order is the ordinary one
fn gr_unsigned(mut r: GpuRange, p: int, q: int, equal: bool) {
    if gn_least(r.n, r.v.lo.d[q]) < 0 { return }
    gr_tighten(r, p, true, gn_const(r.n, 0), GN_TRUE())
    gr_smaller(r, p, q, equal)
}

// The condition c is true (or false) from here on
fn gr_fact(mut r: GpuRange, m: Ir, c: int, yes: bool, depth: int) {
    let op = m.ins.op[c]
    let a = m.ins.a[c]
    let b = m.ins.b[c]
    if depth == 0 { return }
    if (op == O_AND() && yes) || (op == O_OR() && !yes) {
        // Of numbers other than 0 and 1 nothing follows for the parts
        if gn_most(r.n, r.v.hi.d[a]) > 1 || gn_most(r.n, r.v.hi.d[b]) > 1 || gn_least(r.n, r.v.lo.d[a]) < 0 || gn_least(r.n, r.v.lo.d[b]) < 0 { return }
        gr_fact(r, m, a, yes, depth - 1)
        gr_fact(r, m, b, yes, depth - 1)
        return
    }
    if op == O_XOR() && m.ins.op[max2(b, 0)] == O_CONST() {
        if m.ins.x[b] == 1 && gn_most(r.n, r.v.hi.d[a]) <= 1 && gn_least(r.n, r.v.lo.d[a]) >= 0 { gr_fact(r, m, a, !yes, depth - 1) }
        return
    }
    if op != O_ICMP() { return }
    let cond = m.ins.k[c] & 255
    if cond == C_EQ() || cond == C_NE() {
        if (cond == C_EQ()) == yes {
            gr_smaller(r, a, b, true)
            gr_smaller(r, b, a, true)
        } else {
            gr_differs(r, a, b)
            gr_differs(r, b, a)
        }
        return
    }
    // Every other condition says: one of them is below the other one, or equal
    let under = cond == C_LT() || cond == C_LE() || cond == C_ULT() || cond == C_ULE()
    let strict = cond == C_LT() || cond == C_GT() || cond == C_ULT() || cond == C_UGT()
    let first = if under == yes { a } else { b }
    let second = if under == yes { b } else { a }
    if cond >= C_ULT() { gr_unsigned(r, first, second, strict != yes) } else { gr_smaller(r, first, second, strict != yes) }
}

// ---- checks -----------------------------------------------------------------------------------------------------------------------
// Is a < b known, whatever the numbers are? Only the pairs found last are looked at
fn gr_known(r: GpuRange, a: int, b: int) -> bool {
    mut i = r.less.n - 2
    while i >= 0 && i >= r.less.n - 128 {
        if r.less.d[i] == a && r.less.d[i + 1] == b { return true }
        i -= 2
    }
    return false
}

// The condition under which a < b (or a <= b)
fn gr_ordered(mut r: GpuRange, a: int, b: int, equal: bool) -> int {
    if a == b { return if equal { GN_TRUE() } else { GN_NEVER() } }
    if gr_known(r, a, b) { return GN_TRUE() }
    // Any number of 32 bits, for example from a buffer: no length is above it, and a launch that asks fails always
    if gn_least(r.n, r.v.hi.d[a]) >= GN_BIG() / 2 { return GN_NEVER() }
    let c = gn_cond(r.n, if equal { GN_LE() } else { GN_LT() }, r.v.hi.d[a], r.v.lo.d[b])
    if c == GN_NEVER() { return c }
    return gn_both(r.n, c, gr_on(r, a, b))
}

// Is a the number b after it went through a narrower format that holds all it can be? That is how a conversion is tested
fn gr_kept(r: GpuRange, m: Ir, a: int, b: int) -> bool {
    let op = m.ins.op[a]
    mut bits = 0
    mut from = m.ins.a[a]
    if op == O_SEXT8() || op == O_ZEXT8() { bits = 8 }
    if op == O_SEXT16() || op == O_ZEXT16() { bits = 16 }
    if op == O_SEXT() || op == O_ZEXT() {
        if m.ins.op[from] != O_TRUNC() { return false }
        from = m.ins.a[from]
        bits = 32
    }
    if bits == 0 || from != b { return false }
    let least = gn_least(r.n, r.v.lo.d[b])
    let most = gn_most(r.n, r.v.hi.d[b])
    if r.v.on.d[b] != GN_TRUE() { return false }
    if op == O_SEXT8() || op == O_SEXT16() || op == O_SEXT() { return least >= 0 - (1 << (bits - 1)) && most < 1 << (bits - 1) }
    return least >= 0 && most < 1 << bits
}

// The condition under which an icmp gives 1 here
fn gr_holds(mut r: GpuRange, m: Ir, c: int, depth: int) -> int {
    let op = m.ins.op[c]
    let a = m.ins.a[c]
    let b = m.ins.b[c]
    if depth == 0 { return GN_NEVER() }
    if op == O_CONST() { return if gr_word(m, c) != 0 { GN_TRUE() } else { GN_NEVER() } }
    if op == O_AND() {
        if gn_most(r.n, r.v.hi.d[a]) > 1 || gn_most(r.n, r.v.hi.d[b]) > 1 { return GN_NEVER() }
        return gn_both(r.n, gr_holds(r, m, a, depth - 1), gr_holds(r, m, b, depth - 1))
    }
    if op != O_ICMP() { return GN_NEVER() }
    let cond = m.ins.k[c] & 255
    if cond >= C_ULT() {
        // The unsigned order is the ordinary one for numbers that are not negative
        if gn_least(r.n, r.v.lo.d[a]) < 0 || gn_least(r.n, r.v.lo.d[b]) < 0 { return GN_NEVER() }
    }
    if cond == C_LT() || cond == C_ULT() { return gr_ordered(r, a, b, false) }
    if cond == C_LE() || cond == C_ULE() { return gr_ordered(r, a, b, true) }
    if cond == C_GT() || cond == C_UGT() { return gr_ordered(r, b, a, false) }
    if cond == C_GE() || cond == C_UGE() { return gr_ordered(r, b, a, true) }
    if cond == C_EQ() { return if a == b || gr_kept(r, m, a, b) || gr_kept(r, m, b, a) { GN_TRUE() } else { GN_NEVER() } }
    let less = gr_ordered(r, a, b, false)
    if gr_may(r, less) { return less }
    return gr_ordered(r, b, a, false)
}

// Decides on a check in the last pass, then tells what is known behind it
fn gr_check(mut r: GpuRange, m: Ir, v: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    mut c = GN_NEVER()
    if op == O_CHKIDX() {
        c = gn_both(r.n, gr_above(r, r.v.lo.d[a], r.v.on.d[a], 0), gr_ordered(r, a, b, false))
    } else {
        c = gr_holds(r, m, a, 6)
    }
    if r.last != 0 {
        if c == GN_TRUE() || (c >= 0 && r.level >= 2) {
            r.gone.d[v] = 1
            gr_must(r, c)
        } else if op == O_CHKIDX() {
            // One comparison is enough when the length is not negative
            let c2 = gr_above(r, r.v.lo.d[b], r.v.on.d[b], 0)
            if c2 != GN_NEVER() {
                r.sign.d[v] = 1
                gr_must(r, c2)
            }
            if gn_least(r.n, r.v.lo.d[a]) >= 0 { r.sign.d[v] += 2 }
        }
    }
    // Where the launch can decide, the bounds are known already, and narrower ones would only make its program longer
    if gr_may(r, c) {
        if op == O_CHKIDX() {
            ints_push(r.less, a)
            ints_push(r.less, b)
        }
    } else if op == O_CHKIDX() {
        gr_tighten(r, a, true, gn_const(r.n, 0), GN_TRUE())
        gr_tighten(r, b, true, gn_const(r.n, 1), GN_TRUE())
        gr_smaller(r, a, b, false)
    } else {
        gr_fact(r, m, a, true, 6)
    }
}

// Arithmetic that traps. The sizes decide on 64-bit sums already at level 1, because it needs them anyway
fn gr_check_sum(mut r: GpuRange, m: Ir, v: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let narrow = m.ins.ty[v] == T_I32()
    let al = r.v.lo.d[a]
    let ah = r.v.hi.d[a]
    let bl = r.v.lo.d[b]
    let bh = r.v.hi.d[b]
    mut lo = 0 - 1
    mut hi = 0 - 1
    mut on = gr_on(r, a, b)
    if op == O_SADDT() || op == O_UADDT() {
        lo = gn_add(r.n, al, bl)
        hi = gn_add(r.n, ah, bh)
    } else if op == O_SSUBT() || op == O_USUBT() {
        lo = gn_sub(r.n, al, bh)
        hi = gn_sub(r.n, ah, bl)
    } else if gn_is(r.n, al) && gn_is(r.n, ah) && gn_is(r.n, bl) && gn_is(r.n, bh) {
        let p = gn_mul(r.n, al, bl)
        let q = gn_mul(r.n, al, bh)
        let s = gn_mul(r.n, ah, bl)
        let t = gn_mul(r.n, ah, bh)
        lo = gn_widen(r.n, true, gn_widen(r.n, true, p, q), gn_widen(r.n, true, s, t))
        hi = gn_widen(r.n, false, gn_widen(r.n, false, p, q), gn_widen(r.n, false, s, t))
    } else {
        on = gr_above(r, bl, gr_above(r, al, on, 0), 0)
        lo = gn_mul(r.n, al, bl)
        hi = gn_mul(r.n, ah, bh)
    }
    mut c = gn_both(r.n, gn_exists(r.n, lo), gn_exists(r.n, hi))
    if op >= O_UADDT() {
        // For numbers that are not negative the unsigned result fits if the ordinary one does
        if gn_least(r.n, al) < 0 || gn_least(r.n, bl) < 0 { return }
        if op == O_USUBT() { c = if gr_known(r, b, a) { GN_TRUE() } else { gn_both(r.n, c, gn_cond(r.n, GN_LE(), gn_const(r.n, 0), lo)) } }
        if narrow && op != O_USUBT() { c = gn_both(r.n, c, gn_cond(r.n, GN_LE(), hi, gn_const(r.n, 4294967295))) }
    } else if narrow {
        c = gr_between(r, lo, hi, c, 0 - GN_BIG(), GN_BIG() - 1)
    }
    c = gn_both(r.n, c, on)
    if c == GN_TRUE() || (c >= 0 && r.level >= 1 + b2i(narrow)) {
        r.gone.d[v] = 1
        gr_must(r, c)
    }
}

// ---- phis --------------------------------------------------------------------------------------------------------------------------
// Is u the phi v plus a number between r.s.from and r.s.to, without any overflow if r.s.on holds?
fn gr_step(mut r: GpuRange, m: Ir, v: int, u: int, depth: int) -> bool {
    r.s.fuel -= 1
    if u == v {
        r.s.from = 0
        r.s.to = 0
        return true
    }
    if depth == 0 || r.s.fuel < 0 { return false }
    let op = m.ins.op[u]
    if op == O_ADD() || op == O_SADDT() || op == O_SUB() || op == O_SSUBT() {
        let b = m.ins.b[u]
        if m.ins.op[b] != O_CONST() { return false }
        if !gr_step(r, m, v, m.ins.a[u], depth - 1) { return false }
        let c = if op == O_SUB() || op == O_SSUBT() { 0 - gr_word(m, b) } else { gr_word(m, b) }
        if c > 1048576 || c < 0 - 1048576 { return false }
        r.s.from += c
        r.s.to += c
        // Counting to the end of 64 bits in such steps takes longer than any kernel may run
        if m.ins.ty[u] == T_I32() {
            if r.calm.d[u] == 0 { return false }
            r.s.on = gn_both(r.n, r.s.on, r.calm.d[u] - 2)
        }
        return true
    }
    if op == O_PHI() || op == O_SELECT() {
        mut from = 0
        mut to = 0
        let first = b2i(op == O_SELECT())
        mut i = first
        while i < n_uses(m, u) {
            if !gr_step(r, m, v, use_at(m, u, i), depth - 1) { return false }
            from = if i == first { r.s.from } else { min2(from, r.s.from) }
            to = if i == first { r.s.to } else { max2(to, r.s.to) }
            i += 1
        }
        r.s.from = from
        r.s.to = to
        return true
    }
    return false
}

// The steps over all edges that lead back, in r.s.from and r.s.to
fn gr_steps(mut r: GpuRange, k: Gpu, m: Ir, v: int, at: int) -> bool {
    mut from = 0
    mut to = 0
    mut n = 0
    mut i = 0
    r.s.on = GN_TRUE()
    r.s.fuel = 200
    while i < m.ins.b[v] {
        if k.g.num.d[m.pool.d[m.ins.a[v] + 2 * i]] >= at {
            if !gr_step(r, m, v, m.pool.d[m.ins.a[v] + 2 * i + 1], 12) { return false }
            from = if n == 0 { r.s.from } else { min2(from, r.s.from) }
            to = if n == 0 { r.s.to } else { max2(to, r.s.to) }
            n += 1
        }
        i += 1
    }
    r.s.from = from
    r.s.to = to
    return true
}

// A phi of a loop: what comes in, moved by the steps; the other end is what the pass before saw at the end of the loop
fn gr_loop_phi(mut r: GpuRange, k: Gpu, m: Ir, v: int, at: int) {
    let old = r.back.d[v] > 0
    r.back.d[v] = 0
    if r.sure.d[v] != 0 {
        gr_set(r, v, r.d.lo.d[v], r.d.hi.d[v], r.d.on.d[v])
        return
    }
    let entered = r.seen.d[v] > 0
    mut lo = if entered { r.e.lo.d[v] } else { 0 - 1 }
    mut hi = if entered { r.e.hi.d[v] } else { 0 - 1 }
    mut on = if entered { r.e.on.d[v] } else { GN_TRUE() }
    let known = gr_steps(r, k, m, v, at)
    let up = known && r.s.from >= 0
    let down = known && r.s.to <= 0
    r.step.d[v] = if known && r.s.from > 0 { r.s.from } else if known && r.s.to < 0 { 0 - r.s.to } else { 0 }
    if up || down { on = gn_both(r.n, on, r.s.on) }
    if !up { lo = if old { gn_widen(r.n, true, lo, r.l.lo.d[v]) } else { 0 - 1 } }
    if !down { hi = if old { gn_widen(r.n, false, hi, r.l.hi.d[v]) } else { 0 - 1 } }
    if old && ((!up && lo >= 0) || (!down && hi >= 0)) { on = gn_both(r.n, on, r.l.on.d[v]) }
    if m.ins.ty[v] == T_I32() {
        if lo < 0 { lo = gn_const(r.n, 0 - GN_BIG()) }
        if hi < 0 { hi = gn_const(r.n, GN_BIG() - 1) }
    }
    if !gr_may(r, on) {
        gr_any(r, m, v)
        return
    }
    gr_set(r, v, lo, hi, on)
    // More looks would only pile up nodes. Numbers are looked at again: those of an i32 may be only the limits of the type
    if lo >= 0 && hi >= 0 && old { if !gn_is(r.n, hi) || !gn_is(r.n, lo) { r.sure.d[v] = 1 } }
}

// A constant that comes into a loop with its test at the end: the loop is entered if 0 < n, so 0 is at most n - 1
fn gr_entry(mut r: GpuRange, m: Ir, u: int) -> int {
    mut hi = r.v.hi.d[u]
    mut i = r.less.n - 2
    while i >= 0 && i >= r.less.n - 32 {
        let w = r.less.d[i]
        let n = r.less.d[i + 1]
        if m.ins.op[w] == O_CONST() && r.v.on.d[n] < 0 {
            if gr_word(m, w) == gr_word(m, u) { hi = gn_narrow(r.n, false, hi, gn_plus(r.n, r.v.hi.d[n], 0 - 1)) }
        }
        i -= 2
    }
    return hi
}

fn gr_join(mut r: GpuRange, m: Ir, v: int, u: int, back: bool) {
    let lo = r.v.lo.d[u]
    let hi = if m.ins.op[u] == O_CONST() { gr_entry(r, m, u) } else { r.v.hi.d[u] }
    let on = r.v.on.d[u]
    if back {
        if r.back.d[v] == 0 { gb_put(r.l, v, lo, hi, on) } else { gb_put(r.l, v, gn_widen(r.n, true, r.l.lo.d[v], lo), gn_widen(r.n, false, r.l.hi.d[v], hi), gn_both(r.n, r.l.on.d[v], on)) }
        r.back.d[v] += 1
    } else {
        if r.seen.d[v] == 0 { gb_put(r.e, v, lo, hi, on) } else { gb_put(r.e, v, gn_widen(r.n, true, r.e.lo.d[v], lo), gn_widen(r.n, false, r.e.hi.d[v], hi), gn_both(r.n, r.e.on.d[v], on)) }
        r.seen.d[v] += 1
    }
}

// What the end of block b tells about the edge to block `to`
fn gr_edge(mut r: GpuRange, m: Ir, b: int, to: int) {
    let t = m.blk.last[b]
    let op = m.ins.op[t]
    if op == O_BR() {
        if m.ins.b[t] != m.ins.c[t] { gr_fact(r, m, m.ins.a[t], to == m.ins.b[t], 6) }
        return
    }
    if op != O_SWITCH() || to == m.ins.c[t] { return }
    // One number leads here
    mut n = 0
    mut x = 0
    mut i = 0
    while i < m.ins.x[t] {
        if m.pool.d[m.ins.b[t] + 2 * i + 1] == to {
            n += 1
            x = m.pool.d[m.ins.b[t] + 2 * i]
        }
        i += 1
    }
    if n != 1 { return }
    let c = gn_const(r.n, x)
    gr_tighten(r, m.ins.a[t], true, c, GN_TRUE())
    gr_tighten(r, m.ins.a[t], false, c, GN_TRUE())
}

// The values that block b gives to the phis behind it
fn gr_leave(mut r: GpuRange, k: Gpu, m: Ir, b: int) {
    let n = n_succ(m, b)
    mut i = 0
    while i < n {
        let s = succ_at(m, b, i)
        mut v = m.blk.first[s]
        if m.ins.op[v] == O_PHI() {
            let at = r.journal.n
            let pairs = r.less.n
            gr_edge(r, m, b, s)
            while v >= 0 && m.ins.op[v] == O_PHI() {
                mut j = 0
                while j < m.ins.b[v] && m.pool.d[m.ins.a[v] + 2 * j] != b { j += 1 }
                if j < m.ins.b[v] && m.ins.ty[v] <= T_I64() { gr_join(r, m, v, m.pool.d[m.ins.a[v] + 2 * j + 1], k.g.num.d[s] <= k.g.num.d[b]) }
                v = m.ins.nx[v]
            }
            gr_undo(r, at)
            r.less.n = pairs
        }
        i += 1
    }
}

// ---- the walk ------------------------------------------------------------------------------------------------------------------------
fn gr_enter(mut r: GpuRange, k: Gpu, m: Ir, b: int, at: int) {
    let d = k.g.idom.d[at]
    gr_undo(r, r.marks.d[2 * d])
    r.less.n = r.marks.d[2 * d + 1]
    // The end of the block in front tells something if there is no other one
    let p = pred_at(k.g, b, 0)
    mut i = 1
    while i < n_preds(k.g, b) {
        if pred_at(k.g, b, i) != p { return }
        i += 1
    }
    gr_edge(r, m, p, b)
}

// Does an edge lead back to the block?
fn gpu_is_header(k: Gpu, b: int) -> bool {
    mut i = 0
    while i < n_preds(k.g, b) {
        if k.g.num.d[pred_at(k.g, b, i)] >= k.g.num.d[b] { return true }
        i += 1
    }
    return false
}

fn gr_block(mut r: GpuRange, k: Gpu, m: Ir, at: int) {
    let b = k.g.order.d[at]
    if at > 0 { gr_enter(r, k, m, b, at) }
    let header = gpu_is_header(k, b)
    mut v = m.blk.first[b]
    while v >= 0 {
        let op = m.ins.op[v]
        let ty = m.ins.ty[v]
        if ty == T_I32() || ty == T_I64() {
            if op != O_PHI() {
                if op >= O_SADDT() && op <= O_UMULT() && r.last != 0 { gr_check_sum(r, m, v) }
                gr_value(r, m, v)
            } else if header {
                gr_loop_phi(r, k, m, v, at)
            } else {
                gr_set(r, v, r.e.lo.d[v], r.e.hi.d[v], r.e.on.d[v])
            }
            gb_put(r.d, v, r.v.lo.d[v], r.v.hi.d[v], r.v.on.d[v])
        } else if op == O_CHKIDX() || op == O_CHK() {
            gr_check(r, m, v)
        }
        v = m.ins.nx[v]
    }
    gr_leave(r, k, m, b)
    r.marks.d[2 * at] = r.journal.n
    r.marks.d[2 * at + 1] = r.less.n
}

// Every load from the environment that gives an address gets a mark
fn gr_addresses(mut r: GpuRange, k: Gpu, m: Ir, addresses: Ints) {
    r.env = 0 - 1
    mut v = m.blk.first[m.fun.first[k.f]]
    while v >= 0 {
        if m.ins.op[v] == O_PARAM() && m.ins.x[v] == 3 { r.env = v }
        v = m.ins.nx[v]
    }
    mut i = 0
    while i < k.g.order.n {
        mut w = m.blk.first[k.g.order.d[i]]
        while w >= 0 {
            if m.ins.op[w] == O_LOAD() {
                let at = gpu_env_place(m, r.env, w)
                mut j = 0
                while at >= 0 && j < addresses.n {
                    if addresses.d[j] == at { r.gone.d[w] = 2 }
                    j += 1
                }
            }
            w = m.ins.nx[w]
        }
        i += 1
    }
}

fn gpu_range(mut r: GpuRange, mut k: Gpu, m: Ir, addresses: Ints, level: int, rounds: int) {
    if k.bad != 0 { return }
    let n = m.ins.n
    r.level = level
    gn_reset(r.n)
    gb_fill(r.v, n)
    gb_fill(r.d, n)
    gb_fill(r.l, n)
    ints_fill(r.back, n, 0)
    ints_fill(r.gone, n, 0)
    ints_fill(r.sign, n, 0)
    ints_fill(r.calm, n, 0)
    ints_fill(r.step, n, 0)
    ints_fill(r.sure, n, 0)
    ints_fill(r.marks, 2 * k.g.order.n, 0)
    r.must.n = 0
    gr_addresses(r, k, m, addresses)
    gpu_dom_order(k)
    // The end of a loop tells its phis how far they go, so inner loops need a second and a third look
    mut pass = 0
    while pass < 4 {
        r.last = b2i(pass == 3)
        gb_fill(r.e, n)
        ints_fill(r.seen, n, 0)
        r.journal.n = 0
        r.less.n = 0
        mut i = 0
        while i < k.dom.n {
            gr_block(r, k, m, k.dom.d[i])
            i += 1
        }
        gr_undo(r, 0)
        pass += 1
    }
    gr_rounds(r, k, m, rounds)
}

// ---- rounds of loops ---------------------------------------------------------------------------------------------------------------------
// How often a loop can run each time it is entered: a phi that moves by steps of one sign between two bounds
fn gr_turns(mut r: GpuRange, m: Ir, h: int) -> int {
    mut most = 0 - 1
    mut v = m.blk.first[h]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        if r.step.d[v] > 0 && m.ins.ty[v] <= T_I64() {
            let span = gn_sub(r.n, r.d.hi.d[v], r.d.lo.d[v])
            let n = gn_plus(r.n, gn_div(r.n, span, gn_const(r.n, r.step.d[v])), 1)
            let c = gn_both(r.n, r.d.on.d[v], gn_exists(r.n, n))
            if gr_may(r, c) && most < 0 {
                most = n
                r.s.on = gn_both(r.n, r.s.on, c)
            }
        }
        v = m.ins.nx[v]
    }
    return most
}

// The header of the loop around the loop of h; loops nest, so it is the one a level higher around the dominator
fn gr_outer(k: Gpu, h: int) -> int {
    let depth = k.g.depth.d[h] - 1
    mut p = k.g.idom.d[k.g.num.d[h]]
    while depth > 0 {
        let q = k.g.header.d[k.g.order.d[p]]
        if q >= 0 {
            if k.g.depth.d[q] == depth { return q }
        }
        if p == 0 { return 0 - 1 }
        p = k.g.idom.d[p]
    }
    return 0 - 1
}

// All loops of a thread together may run `rounds` times. Those that the launch can bound share one condition, the others count
fn gr_rounds(mut r: GpuRange, k: Gpu, m: Ir, rounds: int) {
    ints_fill(r.need, m.blk.n, 0)
    ints_fill(r.turns, m.blk.n, 0 - 1)
    r.s.on = GN_TRUE()
    let limit = gn_const(r.n, rounds)
    mut total = gn_const(r.n, 0)
    mut i = 0
    while i < k.g.order.n {
        let h = k.g.order.d[i]
        if gpu_is_header(k, h) {
            r.need.d[h] = 1
            if k.g.header.d[h] == h && gr_natural(k, h) {
                let before = r.s.on
                mut n = gr_turns(r, m, h)
                let q = gr_outer(k, h)
                if q >= 0 { n = gn_mul(r.n, n, r.turns.d[q]) }
                let sum = gn_add(r.n, total, n)
                let c = gn_both(r.n, gn_both(r.n, r.s.on, gn_exists(r.n, sum)), gn_cond(r.n, GN_LE(), sum, limit))
                if gr_may(r, c) {
                    r.need.d[h] = 0
                    r.turns.d[h] = n
                    total = sum
                } else {
                    r.s.on = before
                }
            }
        }
        i += 1
    }
    gr_must(r, r.s.on)
    gr_must(r, gn_cond(r.n, GN_LE(), total, limit))
    gr_cost(r, k, m)
}

// Operations of a round. The launchers compare it with the price of a launch, and cut launches that would take too long. A loop
// without a limit counts as this many rounds
fn GR_GUESS() -> int { return 32 }

fn gr_ops(m: Ir, b: int) -> int {
    mut n = 0
    mut v = m.blk.first[b]
    while v >= 0 {
        let op = m.ins.op[v]
        let slow = (op >= O_SDIV() && op <= O_UREM()) || op == O_FDIV() || op == O_FSQRT()
        if slow { n += 16 } else { n += b2i(op >= O_ADD() && op != O_JMP()) }
        v = m.ins.nx[v]
    }
    return n
}

fn gr_cost(mut r: GpuRange, k: Gpu, m: Ir) {
    ints_fill(r.todo, m.blk.n, 0)       // header to operations of the blocks of its loop, without inner loops
    mut own = 0
    for i in irange(0, k.g.order.n) {
        let b = k.g.order.d[i]
        let h = k.g.header.d[b]
        if h >= 0 { r.todo.d[h] += gr_ops(m, b) } else { own += gr_ops(m, b) }
    }
    r.open = 0
    r.cost = gn_const(r.n, own)
    for j in irange(0, k.g.order.n) {
        let head = k.g.order.d[j]
        if r.todo.d[head] > 0 {
            if r.need.d[head] != 0 || r.turns.d[head] < 0 {
                r.open = 1
                let q = gr_outer(k, head)
                r.turns.d[head] = gn_const(r.n, GR_GUESS())
                if q >= 0 { r.turns.d[head] = gn_mul(r.n, r.turns.d[q], r.turns.d[head]) }
            }
            let part = gn_mul(r.n, r.turns.d[head], gn_const(r.n, r.todo.d[head]))
            // A number too large to be computed says enough: this is no cheap kernel
            let sum = gn_add(r.n, r.cost, part)
            if sum >= 0 { r.cost = sum } else { r.open = 1 }
        }
    }
}

// Do all edges that lead back to h come from blocks that h dominates?
fn gr_natural(k: Gpu, h: int) -> bool {
    mut i = 0
    while i < n_preds(k.g, h) {
        let p = pred_at(k.g, h, i)
        if k.g.num.d[p] >= k.g.num.d[h] {
            if !dominates(k.g, h, p) { return false }
        }
        i += 1
    }
    return true
}

// ---- the program of the launch --------------------------------------------------------------------------------------------------------
// Writes the conditions into r.rows; false when there are too many
fn gr_program(mut r: GpuRange) -> bool {
    r.rows.n = 0
    r.count = 0
    let n = r.n.op.n
    ints_fill(r.todo, n, 0)
    r.todo.d[r.cost] = 1
    mut i = 0
    while i < r.must.n {
        r.todo.d[r.must.d[i]] = 1
        i += 1
    }
    // Operands stand in front of the rows that need them
    i = n - 1
    while i >= 0 {
        let op = r.n.op.d[i]
        if r.todo.d[i] != 0 && op >= GN_ADD() {
            // That a node can be computed is tested by computing it
            let only = op == GN_LE() && r.n.op.d[r.n.a.d[i]] == GN_CONST() && r.n.x.d[r.n.a.d[i]] == GN_LOW()
            if only { r.todo.d[i] = 0 } else { r.todo.d[r.n.a.d[i]] = 1 }
            if op != GN_SAR() { r.todo.d[r.n.b.d[i]] = 1 }
        }
        i -= 1
    }
    i = 0
    while i < n {
        let op2 = r.n.op.d[i]
        if r.todo.d[i] != 0 && op2 != GN_BOTH() {
            let row = op2 >= GN_ADD()
            r.todo.d[i] = r.count
            r.count += 1
            put_u32(r.rows, op2 + ((if row { r.todo.d[r.n.a.d[i]] } else { r.n.a.d[i] }) << 16))
            put_u32(r.rows, if row && op2 != GN_SAR() { r.todo.d[r.n.b.d[i]] } else { 0 })
            put_u64(r.rows, r.n.x.d[i])
        }
        i += 1
    }
    put_u32(r.rows, GN_COST() + (r.todo.d[r.cost] << 16))
    put_u32(r.rows, 0)
    put_u64(r.rows, r.open)
    r.count += 1
    return r.count <= GN_MAX_ROWS()
}

fn gpu_rows_word(b: Bytes, at: int, n: int) -> int {
    mut x = 0
    mut i = 0
    while i < n {
        if at + i < b.n { x += b.d[at + i] << (8 * i) }
        i += 1
    }
    return x
}

// Do the rows hold for this grid and this environment? The launchers do the same
fn gpu_rows_hold(rows: Bytes, count: int, env: Bytes, nx: int, ny: int, nz: int, mut vals: Ints) -> bool {
    ints_fill(vals, count, 0)
    mut i = 0
    while i < count {
        let op = gpu_rows_word(rows, 16 * i, 2)
        let ra = gpu_rows_word(rows, 16 * i + 2, 2)
        let rb = gpu_rows_word(rows, 16 * i + 4, 2)
        let x = gpu_rows_word(rows, 16 * i + 8, 8)
        mut y = x
        if op == GN_SIZE() {
            y = if x == 0 { nx } else if x == 1 { ny } else { nz }
        } else if op == GN_ENV() {
            let bits = 8 << (ra >> 1)
            y = gpu_rows_word(env, x, bits / 8)
            if (ra & 1) != 0 { y = (y << (64 - bits)) >> (64 - bits) }
        } else if op > GN_ENV() {
            if ra >= i || rb >= i { return false }
            let a = vals.d[ra]
            let b = vals.d[rb]
            if op == GN_ADD() {
                if !gn_adds(a, b) { return false }
                y = a + b
            } else if op == GN_SUB() {
                if b == GN_LOW() { return false }
                if !gn_adds(a, 0 - b) { return false }
                y = a - b
            } else if op == GN_MUL() {
                if !gn_muls(a, b) { return false }
                y = a * b
            } else if op == GN_DIV() {
                if b < 1 { return false }
                y = a / b
            } else if op == GN_SAR() { y = a >> x }
            else if op == GN_MIN() { y = min2(a, b) }
            else if op == GN_MAX() { y = max2(a, b) }
            else if op == GN_BELOW() { y = a - b2i(a == b) }
            else if op == GN_ABOVE() { y = a + b2i(a == b) }
            else if op == GN_COST() { y = a }
            else if a > b || (op == GN_LT() && a == b) { return false }
        }
        vals.d[i] = y
        i += 1
    }
    return true
}
