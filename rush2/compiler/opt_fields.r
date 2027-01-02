// Numbers that belong together without standing in memory: x, y and z of a point that a loop keeps in registers.
//
// opt_slp.r starts at stores into neighbouring cells. Where a loop has its records in registers there are none; what tells
// that three numbers are one thing is the sum of their squares:
//
//   seeds     x * x + y * y + z * z in the only block of a loop
//   growth    from three numbers to the operands that make them, through phis and back to the same three. An operand is one
//             number for all lanes, or three that belong together, or comes from outside
//   lanes     x and y are one vector of two lanes, z is the lower lane of another one (its upper lane holds a copy). The back
//             end on x86-64 joins both to 256 bits (x64pair.r) when worthwhile
//
// Afterwards square roots and divisions that do not wait for each other are done two at a time: a processor takes as long for
// one as for two, and cannot begin the next one meanwhile (fd_slow).

struct FieldWork {
    of: Ints,           // for each value: its group * 4 + its lane + 1, or 0
    at: Ints,           // place in the block
    l0: Ints,           // groups: their three numbers
    l1: Ints,
    l2: Ints,
    v0: Ints,           // the vector of x and y
    v1: Ints,           // the vector of z
    ext: Ints,          // three for each group: the lane as a number in the block, or -1
    from: Ints,         // numbers in all lanes: the number and its vector
    all: Ints,
    blk: int,
    pre: int
}

fn fd_new() -> FieldWork {
    return FieldWork { of: ints_new(64), at: ints_new(64), l0: ints_new(64), l1: ints_new(64), l2: ints_new(64), v0: ints_new(64), v1: ints_new(64), ext: ints_new(64), from: ints_new(64), all: ints_new(64), blk: 0, pre: 0 }
}

// ---- which numbers belong together ---------------------------------------------------------------------
fn fd_op(op: int) -> bool { return op == O_PHI() || op == O_FADD() || op == O_FSUB() || op == O_FMUL() || op == O_FMA() || op == O_FNMA() || op == O_FNEG() }

fn fd_square(m: Ir, v: int) -> bool { return m.ins.op[v] == O_FMUL() && m.ins.a[v] == m.ins.b[v] }

fn fd_inside(m: Ir, w: FieldWork, v: int) -> bool { return m.ins.blk[v] == w.blk }

// x, y, z as operands: one group, one number, or made outside. New groups wait at the end of the list
fn fd_join(m: Ir, mut w: FieldWork, x: int, y: int, z: int) -> bool {
    if x == y && y == z { return true }
    let g = w.of.d[x]
    if g != 0 || w.of.d[y] != 0 || w.of.d[z] != 0 { return g % 4 == 1 && w.of.d[y] == g + 1 && w.of.d[z] == g + 2 }
    if !fd_inside(m, w, x) && !fd_inside(m, w, y) && !fd_inside(m, w, z) { return true }
    if !fd_inside(m, w, x) || !fd_inside(m, w, y) || !fd_inside(m, w, z) || x == y || y == z || x == z { return false }
    let op = m.ins.op[x]
    if !fd_op(op) || m.ins.op[y] != op || m.ins.op[z] != op { return false }
    if m.ins.ty[x] != T_F64() || m.ins.ty[y] != T_F64() || m.ins.ty[z] != T_F64() { return false }
    let n = w.l0.n
    ints_push(w.l0, x)
    ints_push(w.l1, y)
    ints_push(w.l2, z)
    w.of.d[x] = 4 * n + 1
    w.of.d[y] = 4 * n + 2
    w.of.d[z] = 4 * n + 3
    return true
}

// a * b and b * a are the same: the factor that all three share comes to the same side
fn fd_align(mut m: Ir, first: int, v: int) {
    let op = m.ins.op[v]
    if op != O_FADD() && op != O_FMUL() && op != O_FMA() && op != O_FNMA() { return }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if (a == m.ins.b[first] && b != m.ins.b[first]) || (b == m.ins.a[first] && a != m.ins.a[first]) {
        m.ins.a[v] = b
        m.ins.b[v] = a
    }
}

fn fd_grow(mut m: Ir, mut w: FieldWork, g: int) -> bool {
    let x = w.l0.d[g]
    let y = w.l1.d[g]
    let z = w.l2.d[g]
    if m.ins.op[x] == O_PHI() { return fd_join(m, w, phi_on(m, x, w.blk), phi_on(m, y, w.blk), phi_on(m, z, w.blk)) }
    fd_align(m, x, y)
    fd_align(m, x, z)
    mut i = 0
    while i < n_uses(m, x) {
        if !fd_join(m, w, use_at(m, x, i), use_at(m, y, i), use_at(m, z, i)) { return false }
        i += 1
    }
    return true
}

// Groups from `from` on are none after all
fn fd_forget(mut w: FieldWork, from: int) {
    while w.l0.n > from {
        w.of.d[ints_pop(w.l0)] = 0
        w.of.d[ints_pop(w.l1)] = 0
        w.of.d[ints_pop(w.l2)] = 0
    }
}

fn fd_seed(mut m: Ir, mut w: FieldWork, x: int, y: int, z: int) {
    let from = w.l0.n
    if w.of.n == 0 { ints_fill(w.of, m.ins.n, 0) }
    if w.of.d[x] != 0 || !fd_inside(m, w, x) || x == y { return }
    mut good = fd_join(m, w, x, y, z)
    mut g = from
    while good && g < w.l0.n {
        good = fd_grow(m, w, g)
        g += 1
    }
    if !good { fd_forget(w, from) }
}

fn fd_last(w: FieldWork, g: int) -> int { return max2(w.at.d[w.l0.d[g]], max2(w.at.d[w.l1.d[g]], w.at.d[w.l2.d[g]])) }

// Instructions saved in a round, at most 0 = leave it
fn fd_gain(m: Ir, mut w: FieldWork) -> int {
    mut gain = 0
    for g in irange(0, w.l0.n) {
        if m.ins.op[w.l0.d[g]] != O_PHI() { gain += 2 }
        for i in irange(0, 3) { ints_push(w.ext, 0 - 1) }
    }
    mut v = m.blk.first[w.blk]
    while v >= 0 {
        let mine = w.of.d[v]
        if m.ins.op[v] != O_PHI() {
            for i in irange(0, n_uses(m, v)) {
                let x = use_at(m, v, i)
                if x >= 0 {
                    let g = w.of.d[x]
                    if mine == 0 && g != 0 {
                        // A lane that somebody wants before the vector is there
                        if w.at.d[v] <= fd_last(w, g / 4) { return 0 }
                        let e = 3 * (g / 4) + g % 4 - 1
                        if g % 4 != 1 && w.ext.d[e] != 0 - 2 {
                            w.ext.d[e] = 0 - 2
                            gain -= 1
                        }
                    }
                    if mine % 4 == 1 && fd_inside(m, w, x) && use_at(m, w.l1.d[mine / 4], i) == x { gain -= 1 }
                }
            }
        }
        v = m.ins.nx[v]
    }
    ints_fill(w.ext, w.ext.n, 0 - 1)
    return gain
}

// ---- vectors ----------------------------------------------------------------------------------------------
// Number x in all lanes, for instruction `at`
fn fd_whole(mut m: Ir, mut w: FieldWork, x: int, at: int) -> int {
    for i in irange(0, w.from.n) { if w.from.d[i] == x { return w.all.d[i] } }
    let v = put_in(m, if fd_inside(m, w, x) { at } else { m.blk.last[w.pre] }, O_VSPLAT(), T_V(), x, 0 - 1, 0, VC_2D())
    ints_push(w.from, x)
    ints_push(w.all, v)
    return v
}

fn fd_two(mut m: Ir, x: int, y: int, at: int) -> int {
    let v = put_in(m, at, O_VSPLAT(), T_V(), x, 0 - 1, 0, VC_2D())
    return if x == y { v } else { put_in(m, at, O_VINS(), T_V(), v, y, 1, VC_2D()) }
}

// The operands x, y, z as vectors: half 0 or 1
fn fd_vec(mut m: Ir, mut w: FieldWork, x: int, y: int, z: int, half: int, at: int) -> int {
    if x == y && y == z { return fd_whole(m, w, x, at) }
    let g = w.of.d[x]
    if g != 0 { return if half == 0 { w.v0.d[g / 4] } else { w.v1.d[g / 4] } }
    return if half == 0 { fd_two(m, x, y, m.blk.last[w.pre]) } else { fd_two(m, z, z, m.blk.last[w.pre]) }
}

fn fd_phi(mut m: Ir, w: FieldWork, first: int) -> int {
    let at = m.pool.n
    ints_push(m.pool, w.pre)
    ints_push(m.pool, 0 - 1)
    ints_push(m.pool, w.blk)
    ints_push(m.pool, 0 - 1)
    return put_in(m, first, O_PHI(), T_V(), at, 2, 0, 0)
}

fn fd_emit(mut m: Ir, mut w: FieldWork, g: int, half: int, at: int) -> int {
    let x = w.l0.d[g]
    let y = w.l1.d[g]
    let z = w.l2.d[g]
    let n = n_uses(m, x)
    let a = fd_vec(m, w, m.ins.a[x], m.ins.a[y], m.ins.a[z], half, at)
    let b = if n > 1 { fd_vec(m, w, m.ins.b[x], m.ins.b[y], m.ins.b[z], half, at) } else { 0 - 1 }
    let c = if n > 2 { fd_vec(m, w, m.ins.c[x], m.ins.c[y], m.ins.c[z], half, at) } else { 0 - 1 }
    m.pos = m.ins.pos[x]
    let v = put_in(m, at, slp_vec_op(m.ins.op[x]), T_V(), a, b, 0, VC_2D())
    m.ins.c[v] = c
    return v
}

// The number of group code g (of) for a reader in front of `at`
fn fd_lane(mut m: Ir, w: FieldWork, g: int, at: int) -> int {
    let lane = g % 4 - 1
    return put_in(m, at, O_VEXT(), T_F64(), if lane < 2 { w.v0.d[g / 4] } else { w.v1.d[g / 4] }, 0 - 1, lane % 2, VC_2D())
}

// The same for a reader in the block: made once, behind the vector
fn fd_lane_here(mut m: Ir, mut w: FieldWork, g: int, body: int) -> int {
    let e = 3 * (g / 4) + g % 4 - 1
    if w.ext.d[e] < 0 {
        let v = if g % 4 < 3 { w.v0.d[g / 4] } else { w.v1.d[g / 4] }
        // Both vectors of a group stand side by side
        w.ext.d[e] = fd_lane(m, w, g, if m.ins.op[v] == O_PHI() { body } else { m.ins.nx[w.v1.d[g / 4]] })
    }
    return w.ext.d[e]
}

fn fd_readers(mut m: Ir, mut w: FieldWork, f: int, body: int) {
    let known = w.of.n
    mut b = m.fun.first[f]
    while b >= 0 {
        mut u = m.blk.first[b]
        while u >= 0 {
            mut mine = 0
            if u < known { mine = w.of.d[u] }
            if mine == 0 {
                for i in irange(0, n_uses(m, u)) {
                    let x = use_at(m, u, i)
                    mut g = 0
                    if x >= 0 && x < known { g = w.of.d[x] }
                    if g != 0 {
                        let from = if m.ins.op[u] == O_PHI() { m.pool.d[m.ins.a[u] + 2 * i] } else { b }
                        let e = if from == w.blk { fd_lane_here(m, w, g, body) } else { fd_lane(m, w, g, if from == b && m.ins.op[u] != O_PHI() { u } else { m.blk.last[from] }) }
                        set_use(m, u, i, e)
                    }
                }
            }
            u = m.ins.nx[u]
        }
        b = m.blk.nx[b]
    }
}

fn fd_vectors(mut m: Ir, mut w: FieldWork, f: int) {
    let first = m.blk.first[w.blk]
    mut body = first
    while m.ins.op[body] == O_PHI() { body = m.ins.nx[body] }
    for g in irange(0, w.l0.n) {
        let phi = m.ins.op[w.l0.d[g]] == O_PHI()
        m.pos = m.ins.pos[w.l0.d[g]]
        ints_push(w.v0, if phi { fd_phi(m, w, first) } else { 0 - 1 })
        ints_push(w.v1, if phi { fd_phi(m, w, first) } else { 0 - 1 })
    }
    mut v = body
    while v >= 0 {
        if v < w.of.n && w.of.d[v] != 0 {
            let g = w.of.d[v] / 4
            if w.at.d[v] == fd_last(w, g) {
                let lower = fd_emit(m, w, g, 0, v)
                let upper = fd_emit(m, w, g, 1, v)
                // Nothing but the two stands between them: x64pair.r and fd_lane_here count on it
                ins_unlink(m, lower)
                ins_link_before(m, lower, upper)
                w.v0.d[g] = lower
                w.v1.d[g] = upper
            }
        }
        v = m.ins.nx[v]
    }
    let back = m.blk.last[w.blk]
    for g in irange(0, w.l0.n) {
        let x = w.l0.d[g]
        if m.ins.op[x] == O_PHI() {
            for way in irange(0, 2) {
                let from = if way == 0 { w.pre } else { w.blk }
                let at = if way == 0 { m.blk.last[w.pre] } else { back }
                let a = phi_on(m, x, from)
                let b = phi_on(m, w.l1.d[g], from)
                let c = phi_on(m, w.l2.d[g], from)
                let lower = fd_vec(m, w, a, b, c, 0, at)
                let upper = fd_vec(m, w, a, b, c, 1, at)
                m.pool.d[m.ins.a[w.v0.d[g]] + 2 * way + 1] = lower
                m.pool.d[m.ins.a[w.v1.d[g]] + 2 * way + 1] = upper
            }
        }
    }
    fd_readers(m, w, f, body)
    for g in irange(0, w.l0.n) {
        ins_remove(m, w.l0.d[g])
        ins_remove(m, w.l1.d[g])
        ins_remove(m, w.l2.d[g])
    }
}

fn fd_number(m: Ir, mut w: FieldWork) {
    ints_fill(w.at, m.ins.n, 0)
    mut n = 1
    mut v = m.blk.first[w.blk]
    while v >= 0 {
        w.at.d[v] = n
        n += 1
        v = m.ins.nx[v]
    }
}

// The first two squares in a length already share a vector. Multiply
// them lane by lane and add the two results in the original order.
// Keep the third component's separately rounded or fused operation.
fn fd_squares(mut m: Ir, b: int) {
    mut v = m.blk.first[b]
    while v >= 0 {
        if m.ins.op[v] == O_FADD() && m.ins.ty[v] == T_F64() && fd_square(m, m.ins.a[v]) && fd_square(m, m.ins.b[v]) {
            let x = m.ins.a[m.ins.a[v]]
            let y = m.ins.a[m.ins.b[v]]
            if m.ins.op[x] == O_VEXT() && m.ins.op[y] == O_VEXT() && m.ins.a[x] == m.ins.a[y] && m.ins.x[x] == 0 && m.ins.x[y] == 1 && m.ins.k[x] == VC_2D() && m.ins.k[y] == VC_2D() {
                let p = m.ins.a[x]
                m.pos = m.ins.pos[v]
                let squares = put_in(m, v, O_VFMUL(), T_V(), p, p, 0, VC_2D())
                m.ins.a[v] = squares
                m.ins.b[v] = 0 - 1
                m.ins.op[v] = O_VFADDV()
                m.ins.k[v] = VC_2D()
            }
        }
        v = m.ins.nx[v]
    }
}

fn fd_loop(mut m: Ir, mut w: FieldWork, f: int, b: int) -> bool {
    w.blk = b
    w.pre = 0 - 1
    let first = m.blk.first[b]
    if first < 0 { return false }
    if m.ins.op[first] != O_PHI() || m.ins.b[first] != 2 || phi_on(m, first, b) < 0 { return false }
    let at = m.ins.a[first]
    w.pre = if m.pool.d[at] == b { m.pool.d[at + 2] } else { m.pool.d[at] }
    if m.ins.op[m.blk.last[w.pre]] != O_JMP() { return false }
    w.of.n = 0
    w.l0.n = 0
    w.l1.n = 0
    w.l2.n = 0
    w.v0.n = 0
    w.v1.n = 0
    w.ext.n = 0
    w.from.n = 0
    w.all.n = 0
    mut v = first
    while v >= 0 {
        if m.ins.op[v] == O_FMA() && m.ins.ty[v] == T_F64() && m.ins.a[v] == m.ins.b[v] {
            let s = m.ins.c[v]
            if m.ins.op[s] == O_FADD() {
                let p = m.ins.a[s]
                let q = m.ins.b[s]
                if fd_square(m, p) && fd_square(m, q) { fd_seed(m, w, m.ins.a[p], m.ins.a[q], m.ins.a[v]) }
            } else if m.ins.op[s] == O_FMA() && m.ins.a[s] == m.ins.b[s] {
                let p = m.ins.c[s]
                if fd_square(m, p) { fd_seed(m, w, m.ins.a[p], m.ins.a[s], m.ins.a[v]) }
            }
        }
        v = m.ins.nx[v]
    }
    if w.l0.n == 0 { return false }
    fd_number(m, w)
    if fd_gain(m, w) <= 0 { return false }
    fd_vectors(m, w, f)
    if m.ops.flags[O_NO_RECORDS()] == 0 { fd_squares(m, b) }
    return true
}

// ---- two square roots or divisions at a time --------------------------------------------------------------------
fn fd_is_slow(m: Ir, v: int) -> bool { return (m.ins.op[v] == O_FDIV() || m.ins.op[v] == O_FSQRT()) && m.ins.ty[v] == T_F64() }

// Can v be worked out earlier than it stands?
fn fd_moves(op: int) -> bool {
    return op == O_CONST() || (fd_op(op) && op != O_PHI()) || op == O_FDIV() || op == O_FSQRT() || op == O_FABS() || op == O_VEXT() || op == O_VSPLAT() || op == O_VINS() || op == O_VFADDV() || (op >= O_VFADD() && op <= O_VFSQRT())
}

// Marks what v needs from behind place `lim`. False: it waits for a, or cannot be moved
fn fd_needs(m: Ir, mut w: FieldWork, v: int, a: int, lim: int, depth: int) -> bool {
    if v < 0 { return true }
    if v == a { return false }
    if !fd_inside(m, w, v) || w.at.d[v] < lim || w.of.d[v] != 0 { return true }
    if depth == 0 || !fd_moves(m.ins.op[v]) { return false }
    for i in irange(0, n_uses(m, v)) { if !fd_needs(m, w, use_at(m, v, i), a, lim, depth - 1) { return false } }
    w.of.d[v] = 1
    ints_push(w.l0, v)
    return true
}

// Are x and y worth being made in one vector: both slow, or sums and products of something slow?
fn fd_both(m: Ir, w: FieldWork, x: int, y: int, depth: int) -> bool {
    if x == y || !fd_inside(m, w, x) || !fd_inside(m, w, y) { return false }
    let op = m.ins.op[x]
    if m.ins.op[y] != op || m.ins.ty[x] != T_F64() || m.ins.ty[y] != T_F64() { return false }
    // Complete two independent lengths in the same vector, preserving
    // the precise order of the products, horizontal sums and final FMA.
    if op == O_FMA() && m.ins.a[x] == m.ins.b[x] && m.ins.a[y] == m.ins.b[y] {
        if m.ins.op[m.ins.a[x]] != O_VEXT() || m.ins.op[m.ins.a[y]] != O_VEXT() { return false }
        return m.ins.op[m.ins.c[x]] == O_VFADDV() && m.ins.op[m.ins.c[y]] == O_VFADDV()
    }
    if op == O_FDIV() || op == O_FSQRT() { return true }
    if depth <= 0 || (op != O_FMUL() && op != O_FADD() && op != O_FSUB()) { return false }
    return fd_both(m, w, m.ins.a[x], m.ins.a[y], depth - 1) || fd_both(m, w, m.ins.b[x], m.ins.b[y], depth - 1)
}

// The numbers x and y as a vector for instruction `at`. Without `make` it only lists in v0 what would become part of a vector, and in ext what would be
// taken as a single number
fn fd_twins(mut m: Ir, mut w: FieldWork, x: int, y: int, at: int, depth: int, make: bool) -> int {
    for i in irange(0, w.from.n) { if w.from.d[i] == x && w.l1.d[i] == y { return w.all.d[i] } }
    mut v = 0 - 1
    if fd_both(m, w, x, y, depth) {
        let a = fd_twins(m, w, m.ins.a[x], m.ins.a[y], at, depth - 1, make)
        let b = if m.ins.op[x] == O_FSQRT() { 0 - 1 } else { fd_twins(m, w, m.ins.b[x], m.ins.b[y], at, depth - 1, make) }
        let c = if m.ins.op[x] == O_FMA() { fd_twins(m, w, m.ins.c[x], m.ins.c[y], at, depth - 1, make) } else { 0 - 1 }
        if make {
            m.pos = m.ins.pos[x]
            v = put_in(m, at, slp_vec_op(m.ins.op[x]), T_V(), a, b, 0, VC_2D())
            m.ins.c[v] = c
        }
        ints_push(w.v0, v)
        ints_push(w.v0, x)
        ints_push(w.v0, y)
    } else if make { v = fd_two(m, x, y, at) } else {
        ints_push(w.ext, x)
        ints_push(w.ext, y)
    }
    ints_push(w.from, x)
    ints_push(w.l1, y)
    ints_push(w.all, v)
    return v
}

fn fd_pairs(mut m: Ir, mut w: FieldWork, a: int, b: int, make: bool) {
    w.from.n = 0
    w.l1.n = 0
    w.all.n = 0
    w.v0.n = 0
    w.ext.n = 0
    fd_twins(m, w, a, b, a, 3, make)
}

// Does somebody read a part of the vectors before a, where they will stand? of: 1 = moves in front of a, 2 = part of a vector
fn fd_too_early(m: Ir, mut w: FieldWork, a: int) -> bool {
    for i in irange(0, w.v0.n) {
        if i % 3 != 0 {
            if w.of.d[w.v0.d[i]] == 2 { return true }
            w.of.d[w.v0.d[i]] = 2
        }
    }
    for i in irange(0, w.ext.n) { if w.of.d[w.ext.d[i]] == 2 { return true } }
    mut v = m.blk.first[w.blk]
    while v >= 0 {
        if m.ins.op[v] != O_PHI() && (w.at.d[v] < w.at.d[a] || w.of.d[v] == 1) && w.of.d[v] != 2 {
            for i in irange(0, n_uses(m, v)) {
                let x = use_at(m, v, i)
                if x >= 0 { if w.of.d[x] == 2 { return true } }
            }
        }
        v = m.ins.nx[v]
    }
    return false
}

// a and the later b in one vector where a stands; what b needs comes along
fn fd_slow_two(mut m: Ir, mut w: FieldWork, a: int, b: int) -> bool {
    w.l0.n = 0
    w.v0.n = 0
    mut good = fd_needs(m, w, b, a, w.at.d[a], 24)
    if good {
        fd_pairs(m, w, a, b, false)
        good = !fd_too_early(m, w, a)
    }
    for i in irange(0, w.l0.n) { w.of.d[w.l0.d[i]] = 0 }
    for i in irange(0, w.v0.n) { if i % 3 != 0 { w.of.d[w.v0.d[i]] = 0 } }
    if !good { return false }
    // Operands were listed before their readers
    for i in irange(0, w.l0.n) {
        ins_unlink(m, w.l0.d[i])
        ins_link_before(m, w.l0.d[i], a)
    }
    fd_pairs(m, w, a, b, true)
    // What stood alone reads its lane. Nobody may be left who wants it: then the next pass takes it away
    for i in irange(0, w.v0.n) {
        if i % 3 != 0 {
            let v = w.v0.d[i - i % 3]
            let x = w.v0.d[i]
            ins_unlink(m, x)
            m.ins.op[x] = O_VEXT()
            m.ins.a[x] = v
            m.ins.b[x] = 0 - 1
            m.ins.c[x] = 0 - 1
            m.ins.x[x] = i % 3 - 1
            m.ins.k[x] = VC_2D()
            ins_link_after(m, x, v)
        }
    }
    return true
}

fn fd_slow(mut m: Ir, mut w: FieldWork, b: int) -> bool {
    w.blk = b
    mut n = 0
    mut v = m.blk.first[b]
    while v >= 0 {
        if fd_is_slow(m, v) { n += 1 }
        v = m.ins.nx[v]
    }
    if n < 2 || n > 64 { return false }
    mut any = false
    // Divisions first: the square roots they need go with them
    for turn in irange(0, 2) {
        let op = if turn == 0 { O_FDIV() } else { O_FSQRT() }
        v = m.blk.first[b]
        while v >= 0 {
            let next = m.ins.nx[v]
            if m.ins.op[v] == op && m.ins.ty[v] == T_F64() {
                fd_number(m, w)
                ints_fill(w.of, m.ins.n, 0)
                mut q = next
                while q >= 0 {
                    let behind = m.ins.nx[q]
                    if m.ins.op[q] == op && m.ins.ty[q] == T_F64() {
                        if fd_slow_two(m, w, v, q) {
                            any = true
                            q = 0 - 1
                        } else { q = behind }
                    } else { q = behind }
                }
            }
            v = next
        }
    }
    return any
}

// A loop-invariant factor times one lane of a paired result.
fn fd_scaled_lane(m: Ir, w: FieldWork, v: int, lane: int) -> int {
    if m.ins.op[v] != O_FMUL() || m.ins.ty[v] != T_F64() || fd_inside(m, w, m.ins.a[v]) { return 0 - 1 }
    let x = m.ins.b[v]
    if m.ins.op[x] != O_VEXT() || m.ins.k[x] != VC_2D() || m.ins.x[x] != lane { return 0 - 1 }
    return m.ins.a[x]
}

// Scale both lanes before extracting them. The preheader packs the
// factors once. The first multiply already sees every input it needs.
fn fd_scales(mut m: Ir, w: FieldWork) {
    // fd_loop records the unique incoming block of a self-loop,
    // even when it leaves the components in scalar registers.
    if w.pre < 0 || m.ins.op[m.blk.last[w.pre]] != O_JMP() { return }
    mut x = m.blk.first[w.blk]
    while x >= 0 {
        let pair = fd_scaled_lane(m, w, x, 0)
        if pair >= 0 {
            mut y = m.ins.nx[x]
            mut left = 20
            while y >= 0 && left > 0 {
                if fd_scaled_lane(m, w, y, 1) == pair {
                    m.pos = m.ins.pos[x]
                    let factors = fd_two(m, m.ins.a[x], m.ins.a[y], m.blk.last[w.pre])
                    let product = put_in(m, x, O_VFMUL(), T_V(), factors, pair, 0, VC_2D())
                    for lane in irange(0, 2) {
                        let v = if lane == 0 { x } else { y }
                        m.ins.op[v] = O_VEXT()
                        m.ins.a[v] = product
                        m.ins.b[v] = 0 - 1
                        m.ins.x[v] = lane
                        m.ins.k[v] = VC_2D()
                    }
                    break
                }
                y = m.ins.nx[y]
                left -= 1
            }
        }
        x = m.ins.nx[x]
    }
}

fn opt_fields(mut m: Ir, mut o: Opt, f: int) -> bool {
    lp_table(o.g, m)
    if o.g.w.t.n == 0 { return false }
    mut any = false
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        if o.g.depth.d[b] > 0 {
            let r = o.g.w.t.of.d[b]
            if r >= 0 {
                if !lp_has_call(m, o.g, r) {
                    if fd_loop(m, o.fields, f, b) { any = true }
                    if fd_slow(m, o.fields, b) {
                        if m.ops.flags[O_NO_RECORDS()] == 0 { fd_scales(m, o.fields) }
                        any = true
                    }
                }
            }
        }
        i += 1
    }
    return any
}
