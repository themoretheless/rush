// What loops add up (spec 6.1, docs/lanes.md section 1): the scalar form, which defines the bits. The walk over loops (low_loop.r, low_meta.r)
// calls the functions below at its fixed places; they decide which numbers are accumulators and where their values are kept meanwhile.
//
// Order of the calls for a loop: acc_counts, acc_open, acc_parts and acc_vars (in front of the head, also of every loop inside), then in every round
// acc_round, acc_add for each `v op= e`, acc_round_end; behind the loop acc_close. A way out from the middle calls acc_leave.
//
// Only + - and * of numbers need this: the order of min max & | ^ does not matter, and `if e > v { v = e; at = i }` means what it says.
// An accumulator is a record in Sums.on. The variable itself stays as it is until the loop is left.

fn SU_NODE() -> int { return 0 }        // the loop, and the activation its body belongs to
fn SU_ACT() -> int { return 1 }
fn SU_ROW() -> int { return 2 }         // row of the variable in g.s.vr
fn SU_PLACE() -> int { return 3 }       // node of the place: the variable or a field of it
fn SU_STMT() -> int { return 4 }        // the first statement that changes it
fn SU_OP() -> int { return 5 }          // OP_ADD, OP_MUL
fn SU_TY() -> int { return 6 }
fn SU_FORM() -> int { return 7 }        // SF_*
fn SU_CELL() -> int { return 8 }        // first of its parts in g.cur
fn SU_ONE() -> int { return 9 }         // the only statement that changes it, once in a round at most; 0 = there are more
fn SU_COUNT() -> int { return 10 }      // number of the rounds, -1 = nobody knows it
fn SU_UP() -> int { return 11 }         // the accumulator around with the same place: this loop is one term of its round; -1 = none
fn SU_OLD() -> int { return 12 }        // the variable in front of the loop
fn SU_K() -> int { return 13 }          // in g.cur: number of the round, for loops that have no counter
fn SU_OWN() -> int { return 14 }        // 1 = that is needed
// Floats
fn SU_TERM() -> int { return 15 }       // in g.cur: what the terms of this round make together, -1 = each term goes on at once
fn SU_SLOT() -> int { return 16 }       // 32 lanes; nobody else sees the address, so the vectoriser may keep them in registers
fn SU_HEAP() -> int { return 17 }       // the numbers of the blocks (sum$), -1 = there is only one block
fn SU_LANE() -> int { return 18 }       // number of the lane of this round
fn SU_MASK() -> int { return 19 }       // 31, or 0 when there turn out to be fewer than 16 rounds
fn SU_BLOCKS() -> int { return 20 }     // number of blocks, -1 = there is only one
// Integers
fn SU_SURE() -> int { return 21 }       // 1 = the total is known to fit
fn SU_MOST() -> int { return 22 }       // there are at most 2^k rounds, 63 = nobody knows
fn SU_EACH() -> int { return 23 }       // > 0: a round adds at most this amount, and the number of rounds has to show that the total fits
fn SU_HOW() -> int { return 24 }
fn SU_NEST() -> int { return 25 }        // in g.cur: rounds of this block, + 1, when a loop over blocks stands around the rounds
fn SU_SIZE() -> int { return 26 }

fn SF_WHOLE() -> int { return 1 }       // integers: a sum of small amounts, and lo, hi with 128 bits
fn SF_ORDER() -> int { return 2 }       // floats, one round after the other: the value so far
fn SF_TEXT() -> int { return 3 }        // floats, one statement after the other (inner loops with `while`, `strict`, `break`)
fn SF_LANES() -> int { return 4 }
fn SF_LEAVE() -> int { return 5 }       // floats in a piece of a parallel loop: every round leaves its value (low_par.r)

struct Sums {
    on: Ints,                           // accumulators that are active, the innermost one last
    rows: Ints, known: Imap,            // what accum_scan says of a loop: place in rows + 1 by node
    acc: Accum,                         // its scratch
    nest: Ints,                         // loops over blocks that are open: join behind the rounds of a block, loop, cell of the lanes, limit
    more: int,                          // first cell of the reduction whose loop over blocks begins, + 1
    name: int, less: int,               // the reduction in work (reduce_as)
    heads: Ints, look: Ints,            // address and sizes of tensors that loops read once (low_tensor.r); nodes to visit
    free: Ints                          // slots that nobody uses any more: value, bytes
}
fn sums_new() -> Sums { return Sums { on: ints_new(128), rows: ints_new(256), known: imap_new(256), acc: accum_new(), nest: ints_new(16), more: 0, name: 0, less: 0 - 1, heads: ints_new(64), look: ints_new(64), free: ints_new(16) } }
fn sums_begin(mut g: Low) {             // a new function
    g.s.ext.sums.on.n = 0
    g.s.ext.sums.free.n = 0
    g.s.ext.sums.nest.n = 0
    g.s.ext.sums.heads.n = 0
}

fn su(g: Low, s: int, i: int) -> int { return g.s.ext.sums.on.d[s + i] }
fn su_set(mut g: Low, s: int, i: int, x: int) { g.s.ext.sums.on.d[s + i] = x }

// How many accumulators are active
fn acc_mark(g: Low) -> int { return g.s.ext.sums.on.n }

// ---- which numbers ------------------------------------------------------------------------------------------------------------------------
// The accumulators of loop n as its text shows them: their number, then a row of accum_scan and the first statement for each
fn SR_SIZE() -> int { return AC_SIZE() + 1 }
fn sums_of(mut f: Front, mut g: Low, n: int) -> int {
    let old = imap_get(g.s.ext.sums.known, n + 1)
    if old != 0 { return old - 1 }
    let count = accum_scan(f, g.s.ext.sums.acc, n)
    let at = ints_push(g.s.ext.sums.rows, count)
    for i in irange(0, count) {
        let r = i * AC_SIZE()
        for j in irange(0, AC_SIZE()) { ints_push(g.s.ext.sums.rows, g.s.ext.sums.acc.rows.d[r + j]) }
        ints_push(g.s.ext.sums.rows, change_of(f, g.s.ext.sums.acc.rows.d[r + AC_PLACE()]))
    }
    imap_put(g.s.ext.sums.known, n + 1, at + 1)
    return at
}
// The assignment to the place p: its node stands behind those of its parts
fn change_of(f: Front, p: int) -> int {
    mut x = p + 1
    while x < f.ast.k.n && x < p + 5000 {
        if f.ast.k.d[x] == N_ASSIGN() && f.ast.a.d[x] == p { return x }
        x += 1
    }
    return p
}

// The type of the place p in the present instance
fn sum_type(mut f: Front, mut g: Low, p: int) -> int {
    let ty = ty_of(f, g, p)
    return if f.ty.kind.d[ty] == K_MUT() { ty_head(f.ty, f.ty.a.d[ty]) } else { ty }
}

// Does it matter how many rounds loop n has? 0 = no, 1 = yes, 2 = yes, and the loop is to be written twice, for fewer than 16 rounds and for more
fn acc_counts(mut f: Front, mut g: Low, n: int) -> int {
    if g.dead == 1 { return 0 }
    let at = sums_of(f, g, n)
    mut need = 0
    for i in irange(0, g.s.ext.sums.rows.d[at]) {
        let r = at + 1 + i * SR_SIZE()
        let op = g.s.ext.sums.rows.d[r + AC_OP()]
        if op == OP_ADD() || op == OP_MUL() {
            let ty = sum_type(f, g, g.s.ext.sums.rows.d[r + AC_PLACE()])
            if is_int_ty(ty) { need = max2(need, b2i(op == OP_ADD())) }
            if (ty == TY_F32() || ty == TY_F64()) && g.s.ext.sums.rows.d[r + AC_ORDER()] == 0 { need = 2 }
        }
    }
    if need < 2 || twice_around(g) < 2 && light(f, g, f.ast.c.d[n], 80, 0) >= 0 { return need }
    return 1
}

// Loops around the present place that are being written twice
fn twice_around(g: Low) -> int {
    mut s = 0
    mut out = 0
    while s < g.s.ext.sums.on.n {
        if su(g, s, SU_HOW()) != 0 {
            mut same = false
            if s > 0 { same = su(g, s - SU_SIZE(), SU_NODE()) == su(g, s, SU_NODE()) }
            if !same { out += 1 }
        }
        s += SU_SIZE()
    }
    return out
}

// Nodes that are left of `left` behind the expression or statement n, counted with the functions it calls; below 0: too many, or there is a
// loop, or something that nobody can look into
fn light(mut f: Front, mut g: Low, n: int, left: int, deep: int) -> int {
    let k = f.ast.k.d[n]
    if k == N_FOR() || k == N_WHILE() || k == N_LOOP() || k == N_CLOSURE() || k == N_REDUCE() || k == N_TLET() || k == N_QUANT() || k == N_REGION() || stays_inside(k) { return 0 - 1 }
    mut rest = left - 1
    if k == N_CALL() || k == N_INDEX() || k == N_BIN() || k == N_ASSIGN() {
        let rf = f.ast.rf.d[n]
        if rk(rf) == RK_CALLVAL() { return 0 - 1 }
        if rk(rf) == RK_METHOD() || k == N_CALL() && rk(rf) == RK_DECL() {
            let d = rnum(rf)
            let own = f.de.own.d[d]
            mut open = false
            if own != 0 { open = f.de.kind.d[own] == D_TRAIT() }
            if open {
                // Which function that is depends on the types; those of the library are short
                if pkg_of(f, d) != 1 { return 0 - 1 }
                rest -= 6
            } else if f.de.kind.d[d] == D_FN() && has_body(f, d) {
                if deep > 2 { return 0 - 1 }
                body_need(f, g, d)
                rest = light(f, g, dec(f.ast, f.de.node.d[d], R_BODY()), rest, deep + 1)
            }
        }
    }
    let from = g.s.wk.n
    kids(f.ast, g.s.wk, n)
    let to = g.s.wk.n
    for i in irange(from, to) { if rest >= 0 { rest = light(f, g, g.s.wk.d[i], rest, deep) } }
    g.s.wk.n = from
    return rest
}

// The innermost accumulator for the place p of the variable in row r, -1 = none
fn sum_find(f: Front, g: Low, r: int, p: int) -> int {
    mut s = g.s.ext.sums.on.n - SU_SIZE()
    while s >= 0 {
        if su(g, s, SU_ROW()) == r { if place_same(f.ast, su(g, s, SU_PLACE()), p) { return s } }
        s -= SU_SIZE()
    }
    return 0 - 1
}

// Does a closure that somebody may call inside of the loop change the variable in row r? Nothing in the text of the loop shows that
fn sum_shared(mut f: Front, mut g: Low, r: int) -> bool {
    mut k = 0
    mut out = false
    while k < g.s.lp.muts.n {
        let list = assigned_list(g, g.s.lp.muts.d[k])
        if list != 0 {
            let before = act_enter(g, g.s.lp.muts.d[k + 1])
            for i in irange(0, g.s.fa.pool.d[list]) { if var_row(f, g, g.s.fa.pool.d[list + 1 + i]) == r { out = true } }
            act_enter(g, before)
        }
        k += 2
    }
    return out
}

// ---- a loop begins ----------------------------------------------------------------------------------------------------------------------------
// Loop n begins, control stands in front of it. count = part with the number of its rounds, not above 0 when there are none; -1 = nobody knows it.
// how: 1 = below 16, 2 = at least 16 (the two copies of acc_counts), 0 = count alone tells
fn acc_open(mut f: Front, mut g: Low, n: int, count0: int, how0: int) {
    if g.dead == 1 { return }
    // In a piece of a parallel loop these are the rounds of one block
    let block = g.s.ext.tasks.round == n && g.s.ext.tasks.how == PM_BLOCKS()
    let count = if block { num(g, PAR_BLOCK()) } else { count0 }
    let how = if block { 2 } else { how0 }
    let at = sums_of(f, g, n)
    for i in irange(0, g.s.ext.sums.rows.d[at]) { if g.dead == 0 { sum_open(f, g, n, at + 1 + i * SR_SIZE(), if count == 0 - 1 { count } else { real(g, count) }, how) } }
}

fn sum_open(mut f: Front, mut g: Low, n: int, r: int, count: int, how: int) {
    let op = g.s.ext.sums.rows.d[r + AC_OP()]
    if op != OP_ADD() && op != OP_MUL() { return }
    let p = g.s.ext.sums.rows.d[r + AC_PLACE()]
    let order = g.s.ext.sums.rows.d[r + AC_ORDER()]
    let v = var_row(f, g, g.s.ext.sums.rows.d[r + AC_LOCAL()])
    if g.s.vr.pl.d[v] < 0 { return }
    let q = target(f, g, p)
    let ty = g.s.pl.ty.d[q]
    let whole = is_int_ty(ty)
    if !whole && ty != TY_F32() && ty != TY_F64() { return }
    let up = sum_find(f, g, v, p)
    // The total of integers runs through all loops inside; `while` and its relatives add floats where they stand
    if whole && (op == OP_MUL() || up >= 0) || !whole && order == 2 && up < 0 || sum_shared(f, g, v) { return }
    let s = g.s.ext.sums.on.n
    for i in irange(0, SU_SIZE()) { ints_push(g.s.ext.sums.on, 0) }
    su_set(g, s, SU_NODE(), n)
    su_set(g, s, SU_ACT(), g.s.act)
    su_set(g, s, SU_ROW(), v)
    su_set(g, s, SU_PLACE(), p)
    su_set(g, s, SU_STMT(), g.s.ext.sums.rows.d[r + AC_SIZE()])
    su_set(g, s, SU_OP(), op)
    su_set(g, s, SU_TY(), ty)
    su_set(g, s, SU_ONE(), g.s.ext.sums.rows.d[r + AC_ONE()])
    su_set(g, s, SU_COUNT(), count)
    su_set(g, s, SU_UP(), up)
    su_set(g, s, SU_TERM(), 0 - 1)
    su_set(g, s, SU_SLOT(), 0 - 1)
    su_set(g, s, SU_HEAP(), 0 - 1)
    su_set(g, s, SU_HOW(), how)
    g.m.pos = su(g, s, SU_STMT())
    // In a piece of a parallel loop its totals begin with 0 (low_par.r)
    let old = if g.s.ext.tasks.round == n && whole { num(g, 0) } else if g.s.ext.tasks.round == n { neutral(g, op, ty) } else { real(g, part(g, place_get(f, g, q, p), 0)) }
    su_set(g, s, SU_OLD(), old)
    let k = cur_new(g, 1)
    cur_set(g, k, num(g, 0))
    su_set(g, s, SU_K(), k)
    if whole { whole_open(f, g, s, n) ; return }
    // Few rounds, or an order that the text wants
    mut form = SF_LANES()
    if order == 2 { form = SF_TEXT() }
    else if order == 1 || count == 0 - 1 || how == 1 { form = SF_ORDER() }
    else if how == 0 && is_kst(g, count) { if cval(g, count) < 16 { form = SF_ORDER() } }
    if g.s.ext.tasks.round == n && g.s.ext.tasks.how == PM_ROUNDS() { su_set(g, s, SU_FORM(), SF_LEAVE()) ; return }
    su_set(g, s, SU_FORM(), form)
    if form == SF_LANES() { lanes_open(g, s) ; return }
    let c = cur_new(g, 1)
    cur_set(g, c, if up >= 0 { neutral(g, op, ty) } else { old })
    su_set(g, s, SU_CELL(), c)
}

// 32 lanes for the rounds of a block, and room for the numbers of the blocks when there can be more than one
fn lanes_open(mut g: Low, s: int) {
    let ty = su(g, s, SU_TY())
    let op = su(g, s, SU_OP())
    let count = su(g, s, SU_COUNT())
    let size = fmt_size(num_fmt(ty))
    let known = is_kst(g, count)
    mut one = false
    if known { one = cval(g, count) <= 16384 }
    let at = sum_slot(g, 32 * size)
    su_set(g, s, SU_SLOT(), at)
    if !one { su_set(g, s, SU_HEAP(), sum_slot(g, 132 * size)) }
    lanes_clear(g, op, ty, at)
    su_set(g, s, SU_BLOCKS(), if one { 0 - 1 } else { iop(g, O_SAR(), T_I64(), iop(g, O_ADD(), T_I64(), count, num(g, 16383)), num(g, 14)) })
    if known || su(g, s, SU_HOW()) == 2 { su_set(g, s, SU_MASK(), num(g, 31)) ; return }
    // Fewer than 16 rounds use lane 0 alone, which begins with the variable
    let few = icmp(g, C_LT(), T_I64(), count, num(g, 16))
    su_set(g, s, SU_MASK(), choose(g, few, num(g, 0), num(g, 31)))
    if su(g, s, SU_UP()) < 0 { put_store(g, at, 0 - 1, 0, num_fmt(ty), choose(g, few, su(g, s, SU_OLD()), neutral(g, op, ty))) }
}

// Memory of the frame, one area for loops that do not run together
fn sum_slot(mut g: Low, bytes: int) -> int {
    mut i = 0
    while i < g.s.ext.sums.free.n {
        // The size tells lanes and blocks apart
        if g.s.ext.sums.free.d[i + 1] == bytes {
            let v = g.s.ext.sums.free.d[i]
            let last = g.s.ext.sums.free.n - 2
            g.s.ext.sums.free.d[i] = g.s.ext.sums.free.d[last]
            g.s.ext.sums.free.d[i + 1] = g.s.ext.sums.free.d[last + 1]
            g.s.ext.sums.free.n = last
            return v
        }
        i += 2
    }
    return slot_new(g, bytes, 16)
}
fn slots_back(mut g: Low, s: int) {
    let size = fmt_size(num_fmt(su(g, s, SU_TY())))
    if su(g, s, SU_SLOT()) >= 0 { ints_push(g.s.ext.sums.free, su(g, s, SU_SLOT())) ; ints_push(g.s.ext.sums.free, 32 * size) }
    if su(g, s, SU_HEAP()) >= 0 { ints_push(g.s.ext.sums.free, su(g, s, SU_HEAP())) ; ints_push(g.s.ext.sums.free, 132 * size) }
}

// A loop is going to have a head: parts of the accumulators of loop n that change in every round whatever its text does go to g.w
fn acc_parts(mut f: Front, mut g: Low, n: int) {
    mut s = 0
    while s < g.s.ext.sums.on.n {
        if su(g, s, SU_NODE()) == n && su(g, s, SU_ACT()) == g.s.act { ints_push(g.w, su(g, s, SU_K())) }
        s += SU_SIZE()
    }
}

// Variable v of the present activation is changed in the loop that is going to have a head. true: it is an accumulator, its parts were put into g.w and the
// variable itself stays as it is until acc_close
fn acc_vars(mut f: Front, mut g: Low, v: int) -> bool {
    if g.s.ext.sums.on.n == 0 { return false }
    let r = var_row(f, g, v)
    mut whole = false
    mut s = 0
    while s < g.s.ext.sums.on.n {
        if su(g, s, SU_ROW()) == r {
            let c = su(g, s, SU_CELL())
            let form = su(g, s, SU_FORM())
            if form != SF_LANES() && form != SF_LEAVE() { ints_push(g.w, c) }
            if form == SF_WHOLE() { ints_push(g.w, c + 1) ; ints_push(g.w, c + 2) }
            if su(g, s, SU_TERM()) >= 0 { ints_push(g.w, su(g, s, SU_TERM())) }
            if f.ast.k.d[su(g, s, SU_PLACE())] == N_NAME() { whole = true }
        }
        s += SU_SIZE()
    }
    return whole
}

// ---- a round -------------------------------------------------------------------------------------------------------------------------------------
// A round of loop n begins; k = part with its number from 0 on, -1 = nobody counts them. Only called when acc_open has made accumulators
fn acc_round(mut f: Front, mut g: Low, n: int, k: int) {
    mut s = 0
    while s < g.s.ext.sums.on.n {
        if g.dead == 0 && su(g, s, SU_NODE()) == n && su(g, s, SU_ACT()) == g.s.act {
            let form = su(g, s, SU_FORM())
            if form == SF_LANES() {
                if k == 0 - 1 { su_set(g, s, SU_OWN(), 1) }
                lanes_round(f, g, s, real(g, if k == 0 - 1 { g.cur.d[su(g, s, SU_K())] } else { k }))
            }
            if form == SF_LEAVE() {
                if k == 0 - 1 { su_set(g, s, SU_OWN(), 1) }
                par_round_open(g, s, real(g, if k == 0 - 1 { g.cur.d[su(g, s, SU_K())] } else { k }))
            }
            if (form == SF_LANES() || form == SF_ORDER() || form == SF_LEAVE()) && su(g, s, SU_ONE()) == 0 {
                let t = cur_new(g, 1)
                cur_set(g, t, neutral(g, su(g, s, SU_OP()), su(g, s, SU_TY())))
                su_set(g, s, SU_TERM(), t)
            }
        }
        s += SU_SIZE()
    }
}

// Round j: its lane, and in front of the first round of a block the number of the block before
fn lanes_round(mut f: Front, mut g: Low, s: int, j: int) {
    let cell = su(g, s, SU_NEST()) - 1
    if cell >= 0 { su_set(g, s, SU_LANE(), iop(g, O_AND(), T_I64(), g.cur.d[cell], num(g, 31))) ; return }
    block_next(f, g, s, j)
    su_set(g, s, SU_LANE(), iop(g, O_AND(), T_I64(), j, su(g, s, SU_MASK())))
}
fn block_next(mut f: Front, mut g: Low, s: int, j: int) {
    if su(g, s, SU_BLOCKS()) != 0 - 1 {
        let done = join_open(g, 0)
        let edge = join_open(g, 0)
        edge_pair(g, icmp(g, C_EQ(), T_I64(), iop(g, O_AND(), T_I64(), j, num(g, 16383)), num(g, 0)), edge, done)
        join_close(g, edge)
        let next = join_open(g, 0)
        edge_pair(g, icmp(g, C_NE(), T_I64(), j, num(g, 0)), next, done)
        join_close(g, next)
        if g.dead == 0 {
            block_done(f, g, s, iop(g, O_SUB(), T_I64(), iop(g, O_SHR(), T_I64(), j, num(g, 14)), num(g, 1)))
            lanes_clear(g, su(g, s, SU_OP()), su(g, s, SU_TY()), su(g, s, SU_SLOT()))
        }
        edge_to(g, done, no_val())
        join_close(g, done)
    }
}

// ---- a loop over blocks around the rounds ------------------------------------------------------------------------------------------
// The rounds of a block become a loop of their own that neither tests for the end of a block nor calls anything, so that it can work with
// vectors. Called where a round begins, before round_begin: `at` = cell of the counter, which runs from `from` to `to`. -1 = not needed
fn nest_open(mut f: Front, mut g: Low, n: int, at: int, from: int, to: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    mut any = false
    for q in irange(0, g.s.ext.sums.on.n / SU_SIZE()) { if nested(g, q * SU_SIZE(), n) { any = true } }
    if !any { return 0 - 1 }
    let i = g.cur.d[at]
    let k = real(g, iop(g, O_SUB(), T_I64(), i, from))
    for p in irange(0, g.s.ext.sums.on.n / SU_SIZE()) { if g.dead == 0 && nested(g, p * SU_SIZE(), n) { block_next(f, g, p * SU_SIZE(), k) } }
    let left = iop(g, O_SUB(), T_I64(), to, i)
    let end = real(g, iop(g, O_ADD(), T_I64(), i, iop(g, O_SMIN(), T_I64(), left, num(g, 16384))))
    let lane = cur_new(g, 1)
    cur_set(g, lane, num(g, 0))
    let ne = ints_push(g.s.ext.sums.nest, join_open(g, 0))
    let w = g.w.n
    ints_push(g.w, at)
    ints_push(g.w, lane)
    // A reduction has no variables, only its cells: number of the round and value
    if g.s.ext.sums.more > 0 { for q0 in irange(0, 3) { ints_push(g.w, g.s.ext.sums.more - 1 + q0) } } else { loop_vars(f, g, n) }
    g.m.pos = n
    ints_push(g.s.ext.sums.nest, head_open(g, w))
    ints_push(g.s.ext.sums.nest, lane)
    ints_push(g.s.ext.sums.nest, end)
    for r in irange(0, g.s.ext.sums.on.n / SU_SIZE()) { if nested(g, r * SU_SIZE(), n) { su_set(g, r * SU_SIZE(), SU_NEST(), lane + 1) } }
    return ne
}
fn nested(g: Low, s: int, n: int) -> bool {
    if su(g, s, SU_NODE()) != n || su(g, s, SU_ACT()) != g.s.act || su(g, s, SU_FORM()) != SF_LANES() { return false }
    return su(g, s, SU_BLOCKS()) != 0 - 1 && is_kst(g, su(g, s, SU_MASK()))
}
// The counter has gone on; `round` = scope of what a round allocates
fn nest_close(mut f: Front, mut g: Low, n: int, ne: int, at: int, round: int) {
    if ne < 0 { return }
    let lane = g.s.ext.sums.nest.d[ne + 2]
    if g.dead == 0 { cur_set(g, lane, iop(g, O_ADD(), T_I64(), g.cur.d[lane], num(g, 1))) }
    scope_again(g, round)
    let again = join_open(g, 0)
    if g.dead == 0 { edge_pair(g, icmp(g, C_LT(), T_I64(), g.cur.d[at], g.s.ext.sums.nest.d[ne + 3]), again, g.s.ext.sums.nest.d[ne]) }
    join_close(g, again)
    loop_end(f, g, g.s.ext.sums.nest.d[ne + 1], n)
    join_close(g, g.s.ext.sums.nest.d[ne])
    g.s.ext.sums.nest.n = ne
}

// Block k is complete: its number goes to those of the blocks. The result is their total when it was the last one
fn block_done(mut f: Front, mut g: Low, s: int, k: int) -> int {
    let ty = su(g, s, SU_TY())
    let op = su(g, s, SU_OP())
    let at = su(g, s, SU_SLOT())
    let x = lanes_total(g, op, ty, at)
    return blocks_call(f, g, op, ty, su(g, s, SU_HEAP()), su(g, s, SU_BLOCKS()), k, x)
}

// It is over, also for those who came by `continue`
fn acc_round_end(mut f: Front, mut g: Low, n: int) {
    mut s = 0
    while s < g.s.ext.sums.on.n {
        if su(g, s, SU_NODE()) == n && su(g, s, SU_ACT()) == g.s.act {
            let t = su(g, s, SU_TERM())
            if t >= 0 {
                su_set(g, s, SU_TERM(), 0 - 1)
                sum_put(g, s, g.cur.d[t], 0 - 1, false, false)
            }
            let k = su(g, s, SU_K())
            if su(g, s, SU_OWN()) == 1 { cur_set(g, k, iop(g, O_ADD(), T_I64(), g.cur.d[k], num(g, 1))) }
        }
        s += SU_SIZE()
    }
}

// Statement n: p op= v. true = it was a change of an accumulator and is done. Nothing of it has been evaluated yet
fn acc_add(mut f: Front, mut g: Low, n: int, p: int, op: int, v: int) -> bool {
    if g.s.ext.sums.on.n == 0 || g.dead == 1 { return false }
    if op != OP_ADD() && op != OP_SUB() && op != OP_MUL() { return false }
    let root = place_root(f.ast, p)
    if root == 0 { return false }
    let s = sum_find(f, g, var_row(f, g, root - 1), p)
    if s < 0 { return false }
    if (op == OP_MUL()) != (su(g, s, SU_OP()) == OP_MUL()) { return false }
    let vty = ty_after(f, g, v)
    let ty = su(g, s, SU_TY())
    if su(g, s, SU_FORM()) == SF_WHOLE() {
        let e = ex(f, g, v)
        if g.dead == 1 { return true }
        g.m.pos = n
        whole_add(f, g, s, widen(g, vty, part(g, e, 0)), vty == TY_U64(), op == OP_SUB(), n)
        return true
    }
    // x += a * b rounds once: the two factors are the value
    mut two = op != OP_MUL() && is_float_ty(vty) && is_product(f, g, v)
    mut x = 0
    mut y = 0 - 1
    if two {
        x = part(g, ex(f, g, f.ast.b.d[v]), 0)
        y = part(g, ex(f, g, f.ast.c.d[v]), 0)
    } else { x = part(g, ex(f, g, v), 0) }
    if g.dead == 1 { return true }
    g.m.pos = n
    if vty != ty {
        if two { x = put2(g, O_FMUL(), num_rty(vty), x, y) }
        two = false
        x = num_conv(f, g, n, vty, ty, x)
    }
    sum_put(g, s, x, y, two, op == OP_SUB())
    return true
}

// ---- floats ----------------------------------------------------------------------------------------------------------------------------------------
// What adds or multiplies nothing: -0.0 or 1.0
fn neutral(mut g: Low, op: int, ty: int) -> int {
    if ty == TY_F64() { return kst(g, T_F64(), if op == OP_MUL() { 1023 << 52 } else { 1 << 63 }) }
    return kst(g, T_F32(), if op == OP_MUL() { 127 << 23 } else { 1 << 31 })
}
fn is_neutral(g: Low, op: int, x: int) -> bool {
    if !is_kst(g, x) { return false }
    if g.m.ins.ty[x] == T_F64() { return cval(g, x) == (if op == OP_MUL() { 1023 << 52 } else { 1 << 63 }) }
    return zx32(cval(g, x)) == (if op == OP_MUL() { 127 << 23 } else { 1 << 31 })
}

// acc and one value more: x, or the product x * y with one rounding; minus: taken away
fn one_more(mut g: Low, op: int, ty: int, acc: int, x0: int, y0: int, two: bool, minus: bool) -> int {
    if g.dead == 1 { return 0 - 1 }
    let rt = num_rty(ty)
    let a = real(g, acc)
    let x = real(g, x0)
    let first = is_neutral(g, op, a)
    if two {
        if !first { return put3(g, if minus { O_FNMA() } else { O_FMA() }, rt, x, y0, a) }
        let p = put2(g, O_FMUL(), rt, x, y0)
        return if minus { put1(g, O_FNEG(), rt, p) } else { p }
    }
    if first { return if minus { put1(g, O_FNEG(), rt, x) } else { x } }
    if is_neutral(g, op, x) && !minus { return a }
    return put2(g, if op == OP_MUL() { O_FMUL() } else if minus { O_FSUB() } else { O_FADD() }, rt, a, x)
}

// A value goes to accumulator s: to the terms of the round, to the value so far or to the lane of the round
fn sum_put(mut g: Low, s: int, x: int, y: int, two: bool, minus: bool) {
    if g.dead == 1 { return }
    let ty = su(g, s, SU_TY())
    let op = su(g, s, SU_OP())
    let t = su(g, s, SU_TERM())
    if t < 0 && su(g, s, SU_FORM()) == SF_LANES() {
        let v = real(g, x)
        if !two && !minus && is_neutral(g, op, v) { return }
        let k = num_fmt(ty) + ((if ty == TY_F64() { 3 } else { 2 }) << 4)
        let at = su(g, s, SU_SLOT())
        let i = su(g, s, SU_LANE())
        let old = put_load(g, num_rty(ty), at, i, 0, k)
        put_store(g, at, i, 0, k, one_more(g, op, ty, old, v, y, two, minus))
        return
    }
    if t < 0 && su(g, s, SU_FORM()) == SF_LEAVE() { par_round_put(g, s, x, y, two, minus) ; return }
    let c = if t >= 0 { t } else { su(g, s, SU_CELL()) }
    cur_set(g, c, one_more(g, op, ty, g.cur.d[c], x, y, two, minus))
}

fn lanes_clear(mut g: Low, op: int, ty: int, at: int) {
    if g.dead == 1 { return }
    let z = vec1(g, O_VSPLAT(), shape_of(ty), neutral(g, op, ty))
    for i in irange(0, 2 * fmt_size(num_fmt(ty))) { put_store(g, at, 0 - 1, 16 * i, M_V(), z) }
}

// 32 lanes in memory as one number
fn lanes_total(mut g: Low, op: int, ty: int, at: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let w = g.s.w2.n
    for i in irange(0, 2 * fmt_size(num_fmt(ty))) { ints_push(g.s.w2, put_load(g, T_V(), at, 0 - 1, 16 * i, M_V())) }
    return lanes_join(g, op, ty, w)
}
// 32 lanes in the registers g.s.w2[w..], which are taken off: l[j] += l[j + n] for n = 16 8 4 2 1
fn lanes_join(mut g: Low, op: int, ty: int, w: int) -> int {
    let sh = shape_of(ty)
    let o = if op == OP_MUL() { O_VFMUL() } else { O_VFADD() }
    mut n = g.s.w2.n - w
    while n > 1 {
        n = n / 2
        for j in irange(0, n) { g.s.w2.d[w + j] = vec2(g, o, sh, g.s.w2.d[w + j], g.s.w2.d[w + n + j]) }
    }
    mut v = g.s.w2.d[w]
    g.s.w2.n = w
    if sh == 2 { v = vec2(g, o, sh, v, vec_turn(g, v, 8)) }
    return put2(g, if op == OP_MUL() { O_FMUL() } else { O_FADD() }, num_rty(ty), vec_lane(g, ty, v, 0), vec_lane(g, ty, v, 1))
}

// ---- vectors of the machine: k = shape, 0 = 16b, 1 = 8h, 2 = 4s, 3 = 2d ----------------------------------------------------------------------------------
fn shape_of(ty: int) -> int { return ctz64(16 / (16 / fmt_size(num_fmt(ty)))) }
fn vec1(mut g: Low, op: int, sh: int, a: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    return emit(g.m, op, T_V(), real(g, a), 0 - 1, 0 - 1, 0, sh)
}
fn vec2(mut g: Low, op: int, sh: int, a: int, b: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    return emit(g.m, op, T_V(), x, real(g, b), 0 - 1, 0, sh)
}
// The bytes of v moved down in a circle
fn vec_turn(mut g: Low, v: int, bytes: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    return emit(g.m, O_VEXTQ(), T_V(), real(g, v), real(g, v), 0 - 1, bytes, 0)
}
fn vec_lane(mut g: Low, ty: int, v: int, i: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    return emit(g.m, O_VEXT(), num_rty(ty), real(g, v), 0 - 1, 0 - 1, i, shape_of(ty))
}

// ---- the numbers of the blocks ------------------------------------------------------------------------------------------------------------------------------
// sum$(at, m, k, x): x is number k of m numbers that are added by the same rule: fewer than 16 in order, others in 32 lanes at `at` for each 16384 of
// them, whose numbers go on behind these lanes. Four times this covers every loop. The result counts when k = m - 1
fn blocks_call(mut f: Front, mut g: Low, op: int, ty: int, at: int, m: int, k: int, x: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let name = inst_named(f, g, 0, ty * 2 + b2i(op == OP_MUL()), IK_LANES())
    let p = real(g, at)
    let q = real(g, m)
    let r = real(g, k)
    let y = real(g, x)
    let args = ints_push(g.m.pool, p)
    ints_push(g.m.pool, q)
    ints_push(g.m.pool, r)
    ints_push(g.m.pool, y)
    return emit(g.m, O_CALL(), num_rty(ty), args, 4, 0 - 1, name, bor(A_NOINLINE(), A_COLD()))
}

fn blocks_body(mut g: Low, key: int) {
    let ty = key >> 1
    let op = if (key & 1) == 1 { OP_MUL() } else { OP_ADD() }
    let rt = num_rty(ty)
    let size = fmt_size(num_fmt(ty))
    let c = cur_new(g, 4)                // at, m, k, x
    let w = g.w.n
    for i in irange(0, 4) {
        cur_set(g, c + i, fn_param(g, if i < 3 { T_I64() } else { rt }))
        ints_push(g.w, c + i)
    }
    let loop1 = head_open(g, w)
    let at = g.cur.d[c]
    let m = g.cur.d[c + 1]
    let k = g.cur.d[c + 2]
    let x = g.cur.d[c + 3]
    let few = join_open(g, 0)
    let many = join_open(g, 0)
    edge_pair(g, icmp(g, C_LT(), T_I64(), m, num(g, 16)), few, many)
    join_close(g, many)
    // In lanes
    let i = iop(g, O_AND(), T_I64(), k, num(g, 16383))
    let ready = join_open(g, 0)
    let fresh = join_open(g, 0)
    edge_pair(g, icmp(g, C_EQ(), T_I64(), i, num(g, 0)), fresh, ready)
    join_close(g, fresh)
    lanes_clear(g, op, ty, at)
    edge_to(g, ready, no_val())
    join_close(g, ready)
    let lane = iop(g, O_AND(), T_I64(), i, num(g, 31))
    let fm = num_fmt(ty) + (ctz64(size) << 4)
    put_store(g, at, lane, 0, fm, one_more(g, op, ty, put_load(g, rt, at, lane, 0, fm), x, 0 - 1, false, false))
    let full = join_open(g, 0)
    let more = join_open(g, 0)
    let last = icmp(g, C_EQ(), T_I64(), k, iop(g, O_SUB(), T_I64(), m, num(g, 1)))
    edge_pair(g, iop(g, O_OR(), T_I32(), last, icmp(g, C_EQ(), T_I64(), i, num(g, 16383))), full, more)
    join_close(g, more)
    ret1(g, x)
    join_close(g, full)
    cur_set(g, c + 3, lanes_total(g, op, ty, at))
    cur_set(g, c, iop(g, O_ADD(), T_I64(), at, num(g, 32 * size)))
    cur_set(g, c + 1, iop(g, O_SHR(), T_I64(), iop(g, O_ADD(), T_I64(), m, num(g, 16383)), num(g, 14)))
    cur_set(g, c + 2, iop(g, O_SHR(), T_I64(), k, num(g, 14)))
    head_close(g, loop1)
    // In order, the value so far in the first lane
    join_close(g, few)
    let begin = join_open(g, 0)
    let on = join_open(g, 0)
    edge_pair(g, icmp(g, C_EQ(), T_I64(), k, num(g, 0)), begin, on)
    join_close(g, on)
    let sum = one_more(g, op, ty, put_load(g, rt, at, 0 - 1, 0, num_fmt(ty)), x, 0 - 1, false, false)
    put_store(g, at, 0 - 1, 0, num_fmt(ty), sum)
    ret1(g, sum)
    join_close(g, begin)
    put_store(g, at, 0 - 1, 0, num_fmt(ty), x)
    ret1(g, x)
}

// The total of the lanes behind the last round
fn lanes_close(mut f: Front, mut g: Low, s: int) -> int {
    let ty = su(g, s, SU_TY())
    let op = su(g, s, SU_OP())
    let up = su(g, s, SU_UP())
    let count = su(g, s, SU_COUNT())
    let at = su(g, s, SU_SLOT())
    let row = row(f, g, ty)
    let all = join_open(g, row)
    if !is_kst(g, su(g, s, SU_MASK())) {
        let few = join_open(g, 0)
        let many = join_open(g, 0)
        edge_pair(g, icmp(g, C_LT(), T_I64(), count, num(g, 16)), few, many)
        join_close(g, few)
        edge_to(g, all, val1(g, put_load(g, num_rty(ty), at, 0 - 1, 0, num_fmt(ty))))
        join_close(g, many)
    }
    mut r = 0 - 1
    if su(g, s, SU_BLOCKS()) == 0 - 1 { r = lanes_total(g, op, ty, at) } else {
        let sum = join_open(g, row)
        let one = join_open(g, 0)
        let more = join_open(g, 0)
        edge_pair(g, icmp(g, C_GT(), T_I64(), count, num(g, 16384)), more, one)
        join_close(g, one)
        if g.dead == 0 { edge_to(g, sum, val1(g, lanes_total(g, op, ty, at))) }
        join_close(g, more)
        if g.dead == 0 { edge_to(g, sum, val1(g, block_done(f, g, s, iop(g, O_SUB(), T_I64(), su(g, s, SU_BLOCKS()), num(g, 1))))) }
        r = part(g, join_close(g, sum), 0)
    }
    if up < 0 { r = one_more(g, op, ty, su(g, s, SU_OLD()), r, 0 - 1, false, false) }
    edge_to(g, all, val1(g, r))
    return part(g, join_close(g, all), 0)
}

// ---- integers -------------------------------------------------------------------------------------------------------------------------------------------------
fn whole_open(mut f: Front, mut g: Low, s: int, n: int) {
    let ty = su(g, s, SU_TY())
    let old = widen(g, ty, su(g, s, SU_OLD()))
    su_set(g, s, SU_OLD(), old)
    su_set(g, s, SU_FORM(), SF_WHOLE())
    su_set(g, s, SU_SURE(), b2i(!chk_wanted(f, g, su(g, s, SU_STMT()), K_ADD())))
    let c = cur_new(g, 3)
    cur_set(g, c, num(g, 0))
    cur_set(g, c + 1, old)
    cur_set(g, c + 2, if ty == TY_U64() { num(g, 0) } else { iop(g, O_SAR(), T_I64(), old, num(g, 63)) })
    su_set(g, s, SU_CELL(), c)
    // (y, x) in (a..b, c..d): the product of two counts may be cut off
    if f.ast.k.d[n] == N_FOR() { if f.ast.k.d[f.ast.b.d[n]] == N_TUPLE() { su_set(g, s, SU_COUNT(), 0 - 1) } }
    su_set(g, s, SU_MOST(), rounds_most(f, g, n, su(g, s, SU_COUNT()), su(g, s, SU_HOW())))
}

// k: loop n has at most 2^k rounds; 63 = who knows
fn rounds_most(mut f: Front, mut g: Low, n: int, count: int, how: int) -> int {
    if how == 1 { return 4 }
    if count == 0 - 1 || f.ast.k.d[n] != N_FOR() { return 63 }
    if is_kst(g, count) { return 64 - clz64(max2(cval(g, count), 0)) }
    // The elements lie in memory, which has 2^47 bytes
    mut ty = ty_after(f, g, f.ast.b.d[n])
    if f.ty.kind.d[ty] == K_MUT() { ty = ty_head(f.ty, f.ty.a.d[ty]) }
    let k = f.ty.kind.d[ty]
    if k != K_RUN() && k != K_MRUN() && !of_lang(f, ty, LANG_LIST()) { return 63 }
    let size = row_of_size(f, g, run_elem(f, ty))
    if size == 0 { return 63 }
    return 47 - (63 - clz64(size))
}

// An amount that the number x never goes beyond, 0 = nobody knows one. wide: x is a u64
fn amount(g: Low, x: int, wide: bool) -> int {
    if is_kst(g, x) {
        let c = cval(g, x)
        if wide && c < 0 || c == MIN64() { return 0 }
        return if c < 0 { 0 - c } else { c }
    }
    let b = num_bits(g, x, 0)
    if b > 61 || wide && !no_sign(g, x) { return 0 }
    return 1 << b
}

// Is the i64 number x certainly not negative?
fn no_sign(g: Low, x: int) -> bool {
    let op = g.m.ins.op[x]
    if op == O_ZEXT() || op == O_ZEXT8() || op == O_ZEXT16() || op == O_CLZ() || op == O_CTZ() || op == O_POPCNT() { return true }
    if op == O_LOAD() {
        let fm = g.m.ins.k[x] & 15
        return fm == M_U8() || fm == M_U16() || fm == M_U32()
    }
    if op == O_CONST() { return g.m.ins.x[x] >= 0 }
    if op == O_AND() || op == O_SHR() {
        let b = g.m.ins.b[x]
        return is_kst(g, b) && cval(g, b) >= (if op == O_AND() { 0 } else { 1 })
    }
    return false
}

// (lo, hi) + x or - x with 128 bits; wide: x is a u64
fn pair_add(mut g: Low, lo: int, hi: int, x0: int, wide: bool, minus: bool) -> int {
    let x = real(g, x0)
    let a = real(g, lo)
    let top = if wide || no_sign(g, x) { num(g, 0) } else { iop(g, O_SAR(), T_I64(), x, num(g, 63)) }
    if minus {
        let borrow = iun(g, O_ZEXT(), T_I64(), icmp(g, C_ULT(), T_I64(), a, x))
        let low = iop(g, O_SUB(), T_I64(), a, x)
        return val2(g, low, iop(g, O_SUB(), T_I64(), iop(g, O_SUB(), T_I64(), hi, top), borrow))
    }
    let r = iop(g, O_ADD(), T_I64(), a, x)
    let carry = iun(g, O_ZEXT(), T_I64(), icmp(g, C_ULT(), T_I64(), r, x))
    return val2(g, r, iop(g, O_ADD(), T_I64(), iop(g, O_ADD(), T_I64(), hi, top), carry))
}

// The number x (wide: a u64) is added to the total s, or taken from it
fn whole_add(mut f: Front, mut g: Low, s: int, x0: int, wide: bool, minus: bool, n: int) {
    let c = su(g, s, SU_CELL())
    let x = real(g, x0)
    let op = if minus { O_SUB() } else { O_ADD() }
    if su(g, s, SU_SURE()) == 1 { cur_set(g, c + 1, iop(g, op, T_I64(), g.cur.d[c + 1], x)) ; return }
    let most = amount(g, x, wide)
    if most == 0 && is_kst(g, x) { if cval(g, x) == 0 { return } }
    if su(g, s, SU_ONE()) != 0 && most > 0 {
        // Once in a round: how many rounds there are tells that these amounts need no more than 64 bits
        if most <= (1 << 62) >> su(g, s, SU_MOST()) { cur_set(g, c, iop(g, op, T_I64(), g.cur.d[c], x)) ; return }
        if most <= 64 && su(g, s, SU_COUNT()) != 0 - 1 {
            su_set(g, s, SU_EACH(), most)
            cur_set(g, c, iop(g, op, T_I64(), g.cur.d[c], x))
            return
        }
    }
    // It takes years until small amounts do not fit any more
    if most > 0 && most <= 64 { cur_set(g, c, ar_exact(f, g, n, if minus { OP_SUB() } else { OP_ADD() }, TY_INT(), g.cur.d[c], x)) ; return }
    let v = pair_add(g, g.cur.d[c + 1], g.cur.d[c + 2], x, wide, minus)
    cur_set(g, c + 1, part(g, v, 0))
    cur_set(g, c + 2, part(g, v, 1))
}

// The exact number t as one of type ty, or the task ends
fn fit_or_stop(mut g: Low, ty: int, t: int, site: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, t)
    if ty == TY_INT() { return x }
    let w = wrap_to(g, ty, x)
    if !surely_fits(g, ty, x) { must(g, icmp(g, C_EQ(), T_I64(), widen(g, ty, w), x), site) }
    return w
}

// The total. end: the loop has come to its end, so all its rounds are counted
fn whole_close(mut f: Front, mut g: Low, s: int, end: bool) -> int {
    let ty = su(g, s, SU_TY())
    let c = su(g, s, SU_CELL())
    let low = real(g, g.cur.d[c])
    let lo = real(g, g.cur.d[c + 1])
    let hi = real(g, g.cur.d[c + 2])
    let old = real(g, su(g, s, SU_OLD()))
    if su(g, s, SU_SURE()) == 1 && g.s.ext.tasks.round == su(g, s, SU_NODE()) { par_leave(g, s / SU_SIZE(), lo, num(g, 0)) ; return 0 - 1 }
    if su(g, s, SU_SURE()) == 1 { return wrap_to(g, ty, lo) }
    let site = site_at(f, g, K_ADD(), su(g, s, SU_STMT()))
    if end && su(g, s, SU_EACH()) > 0 { rounds_fit(g, s, low, site) }
    if g.dead == 1 { return 0 - 1 }
    let small = is_kst(g, low) && cval(g, low) == 0
    if g.s.ext.tasks.round == su(g, s, SU_NODE()) {
        let u = if small { val2(g, lo, hi) } else { pair_add(g, lo, hi, low, false, false) }
        par_leave(g, s / SU_SIZE(), part(g, u, 0), part(g, u, 1))
        return 0 - 1
    }
    if lo == old && ty != TY_U64() {
        // Nothing but small amounts
        if is_kst(g, old) { if cval(g, old) == 0 { return fit_or_stop(g, ty, low, site) } }
        return fit_or_stop(g, ty, if small { old } else { emit(g.m, O_SADDT(), T_I64(), old, low, 0 - 1, site, 0) }, site)
    }
    let v = if small { val2(g, lo, hi) } else { pair_add(g, lo, hi, low, false, false) }
    let a = part(g, v, 0)
    let b = part(g, v, 1)
    if ty == TY_U64() {
        must(g, icmp(g, C_EQ(), T_I64(), b, num(g, 0)), site)
        return a
    }
    must(g, icmp(g, C_EQ(), T_I64(), b, iop(g, O_SAR(), T_I64(), a, num(g, 63))), site)
    return fit_or_stop(g, ty, a, site)
}

// Each round added at most SU_EACH: this many rounds cannot leave the 64 bits. More of them would run for years, but the optimiser knows some sums without a loop
fn rounds_fit(mut g: Low, s: int, low: int, site: int) {
    let n = real(g, su(g, s, SU_COUNT()))
    let most = MAX64() / su(g, s, SU_EACH())
    if most < MAX64() { must(g, icmp(g, C_LE(), T_I64(), n, num(g, most)), site) }
    // The distance between two numbers may itself be too large: then it looks negative although there were rounds
    if g.dead == 1 { return }
    if g.m.ins.op[n] == O_SUB() { must(g, iop(g, O_OR(), T_I32(), icmp(g, C_GE(), T_I64(), n, num(g, 0)), icmp(g, C_EQ(), T_I64(), low, num(g, 0))), site) }
}

// ---- a loop is left -------------------------------------------------------------------------------------------------------------------------------------------------
// Accumulator s has its last value: it goes to the variable, or as one term to the round of the loop around
fn sum_end(mut f: Front, mut g: Low, s: int, end: bool) {
    if su(g, s, SU_ROW()) < 0 { return }         // of a reduction whose value is given up
    let before = act_enter(g, su(g, s, SU_ACT()))
    let pos = g.m.pos
    let n = su(g, s, SU_STMT())
    g.m.pos = n
    let form = su(g, s, SU_FORM())
    if form == SF_LANES() && !end { ice(f, g, "a sum in lanes is left early", n) }
    let r = if form == SF_WHOLE() { whole_close(f, g, s, end) } else if form == SF_LANES() { lanes_close(f, g, s) } else if form == SF_LEAVE() { 0 - 1 } else { real(g, g.cur.d[su(g, s, SU_CELL())]) }
    let piece = g.s.ext.tasks.round != 0 && g.s.ext.tasks.round == su(g, s, SU_NODE())
    if g.dead == 0 && piece && (form == SF_LANES() || form == SF_ORDER() && g.s.ext.tasks.thread == 1) { put_store(g, par_value_at(g, s, 0 - 1), 0 - 1, 0, num_fmt(su(g, s, SU_TY())), r) }
    if g.dead == 0 && !piece {
        if su(g, s, SU_UP()) >= 0 { sum_put(g, su(g, s, SU_UP()), r, 0 - 1, false, false) }
        else { assign_to(f, g, target(f, g, su(g, s, SU_PLACE())), val1(g, r), su(g, s, SU_TY()), n) }
    }
    g.m.pos = pos
    act_enter(g, before)
}

// Loop n has come to its end: the variables get their values, totals are tested, the accumulators behind number `mark` are taken off.
// g.dead == 1: nobody arrives here, they are only taken off
fn acc_close(mut f: Front, mut g: Low, mark: int, n: int) {
    while g.s.ext.sums.on.n > mark {
        let s = g.s.ext.sums.on.n - SU_SIZE()
        if g.dead == 0 { sum_end(f, g, s, true) }
        slots_back(g, s)
        g.s.ext.sums.on.n = s
    }
}

// Control leaves the loops whose accumulators stand behind number `mark` from the middle (break, return, `?`, continue of a loop outside): the same for this way
// alone, the accumulators stay active for what the text says behind it
fn acc_leave(mut f: Front, mut g: Low, mark: int, n: int) {
    mut s = g.s.ext.sums.on.n - SU_SIZE()
    while s >= mark && g.dead == 0 {
        sum_end(f, g, s, false)
        s -= SU_SIZE()
    }
}

// ---- sum[k](e) and its relatives -------------------------------------------------------------------------------------------------------------------------------------
// The type of what an expression names, also through `mut`
fn ty_under(mut f: Front, mut g: Low, e: int) -> int {
    let ty = ty_after(f, g, e)
    return if f.ty.kind.d[ty] == K_MUT() { ty_head(f.ty, f.ty.a.d[ty]) } else { ty }
}

fn num_of_any(mut f: Front, mut g: Low, e: int) -> int {
    if f.ast.k.d[e] == N_INT() && f.ast.cv.d[e] == 0 { return num(g, f.ast.a.d[e]) }
    return widen(g, ty_after(f, g, e), part(g, ex(f, g, e), 0))
}

// Where index number a of a list begins and ends: two parts
fn over_range(mut f: Front, mut g: Low, a: int) -> int {
    let span = f.ast.a.d[a]
    if f.ast.d.d[a] == 0 {
        // The type of a written end is a length when the range begins with 0
        let e0 = f.ast.b.d[span]
        if f.ast.k.d[span] == N_RANGE() && f.ast.c.d[span] == 0 && f.ast.k.d[e0] == N_INT() && f.ast.cv.d[e0] == 0 {
            if f.ast.a.d[span] == 0 { return val2(g, num(g, 0), num(g, f.ast.a.d[e0])) }
            return val2(g, num_of_any(f, g, f.ast.a.d[span]), num(g, f.ast.a.d[e0]))
        }
        return ex_range(f, g, span)
    }
    // The run in whose brackets it stands first
    let e = f.ast.a.d[f.ast.d.d[a]]
    let ty = ty_under(f, g, e)
    let k = f.ty.kind.d[ty]
    if is_tensor(f, ty) { return val2(g, num(g, 0), tensor_dim(f, g, pl_through(f, g, pl(f, g, e)), f.ast.xt.d[a])) }
    if f.ast.xt.d[a] != 0 || k != K_RUN() && k != K_MRUN() && k != K_ARR() && !of_lang(f, ty, LANG_LIST()) {
        later(f, g, "indices of tensors", a)
        return val2(g, num(g, 0), num(g, 0))
    }
    return val2(g, num(g, 0), part(g, run_seen(f, g, place_val(g, ex(f, g, e), row(f, g, ty), ty)), 1))
}

// A record for a sum that no variable holds
fn reduce_open(mut f: Front, mut g: Low, n: int, op: int, ty: int, count: int, many: bool, how: int) -> int {
    let s = g.s.ext.sums.on.n
    for i in irange(0, SU_SIZE()) { ints_push(g.s.ext.sums.on, 0) }
    su_set(g, s, SU_NODE(), n)
    su_set(g, s, SU_ACT(), g.s.act)
    su_set(g, s, SU_ROW(), 0 - 1)
    su_set(g, s, SU_STMT(), n)
    su_set(g, s, SU_OP(), op)
    su_set(g, s, SU_TY(), ty)
    su_set(g, s, SU_ONE(), n)
    su_set(g, s, SU_UP(), 0 - 1)
    su_set(g, s, SU_TERM(), 0 - 1)
    su_set(g, s, SU_SLOT(), 0 - 1)
    su_set(g, s, SU_HEAP(), 0 - 1)
    let whole = is_int_ty(ty)
    su_set(g, s, SU_COUNT(), if whole && many { 0 - 1 } else { count })
    if whole { su_set(g, s, SU_OLD(), num(g, 0)) ; whole_open(f, g, s, n) ; return s }
    // sum begins with 0.0, product with 1.0
    let start = if op == OP_MUL() { neutral(g, op, ty) } else { kst(g, num_rty(ty), 0) }
    su_set(g, s, SU_OLD(), start)
    mut chain = reduce_order(f, g.s.ext.sums.acc, n)
    if is_kst(g, count) { if cval(g, count) < 16 { chain = true } }
    // how: 1 = below 16 rounds, 2 = at least 16, 0 = nobody has asked
    if how == 1 { chain = true }
    su_set(g, s, SU_HOW(), how)
    su_set(g, s, SU_FORM(), if chain { SF_ORDER() } else { SF_LANES() })
    if !chain { lanes_open(g, s) ; return s }
    let c = cur_new(g, 1)
    cur_set(g, c, start)
    su_set(g, s, SU_CELL(), c)
    return s
}

fn ex_reduce(mut f: Front, mut g: Low, n: int) -> int {
    let name = f.ast.a.d[n]
    if name != NM_LOGSUMEXP() { return reduce_as(f, g, n, name, 0 - 1) }
    // m + ln(sum(exp(e - m))) with m = the greatest e; e has no effects, so it may be computed twice
    let ty = ty_after(f, g, f.ast.c.d[n])
    let m = part(g, reduce_as(f, g, n, NM_MAX(), 0 - 1), 0)
    if g.dead == 1 { return none_of(f, g, ty_of(f, g, n)) }
    let s = reduce_as(f, g, n, NM_SUM(), real(g, m))
    if g.dead == 1 { return none_of(f, g, ty_of(f, g, n)) }
    return val1(g, put2(g, O_FADD(), num_rty(ty), real(g, m), real(g, part(g, method_value(f, g, ty, "ln", s, n), 0))))
}
// Reduction n as if it were called `name`. less >= 0: the terms are exp(e - less)
fn reduce_as(mut f: Front, mut g: Low, n: int, name: int, less: int) -> int {
    if name == NM_SOFTMAX() { later(f, g, "softmax inside of another expression", n) ; return none_of(f, g, ty_of(f, g, n)) }
    let list = f.ast.b.d[n]
    let many = list_len(f.ast, list)
    let w = g.s.w2.n                     // for each index: begin, end, its number now
    mut count = num(g, 1)
    for i in irange(0, many) {
        let r = over_range(f, g, list_at(f.ast, list, i))
        if g.dead == 1 { g.s.w2.n = w ; return none_of(f, g, ty_of(f, g, n)) }
        let from = real(g, part(g, r, 0))
        let to = real(g, part(g, r, 1))
        let c = iop(g, O_SUB(), T_I64(), to, from)
        count = iop(g, O_MUL(), T_I64(), count, choose(g, icmp(g, C_GT(), T_I64(), c, num(g, 0)), c, num(g, 0)))
        ints_push(g.s.w2, from)
        ints_push(g.s.w2, to)
        ints_push(g.s.w2, 0)
    }
    g.m.pos = n
    let e = f.ast.c.d[n]
    let ty = ty_after(f, g, e)
    let adds = name == NM_SUM() || name == NM_MEAN() || name == NM_PRODUCT() && !is_int_ty(ty)
    let extreme = name == NM_MIN() || name == NM_MAX() || name == NM_ARGMIN() || name == NM_ARGMAX()
    let mark = acc_mark(g)
    // Cells: number of the round, the value so far, then the place of the greatest
    let c0 = cur_new(g, 2 + many)
    cur_set(g, c0, num(g, 0))
    mut start = num(g, if name == NM_PRODUCT() { 1 } else { 0 })
    if name == NM_ANY() || name == NM_ALL() { start = truth(g, name == NM_ALL()) }
    if extreme {
        must(g, icmp(g, C_GT(), T_I64(), count, num(g, 0)), site_at(f, g, 15, n))
        start = kst(g, num_rty(ty), if ty == TY_F32() { 2143289344 } else if ty == TY_F64() { (2047 << 52) + (1 << 51) } else { 0 })
    }
    cur_set(g, c0 + 1, start)
    for q in irange(0, many) { cur_set(g, c0 + 2 + q, num(g, 0)) }
    let op = if name == NM_PRODUCT() { OP_MUL() } else { OP_ADD() }
    let before = g.s.ext.sums.name
    let old = g.s.ext.sums.less
    g.s.ext.sums.name = name
    g.s.ext.sums.less = less
    mut out = 0 - 1
    // One index and a number of rounds that nobody knows: written twice like a loop, so that the lanes stand alone in their loop
    let twice = adds && many == 1 && !is_int_ty(ty) && g.dead == 0 && !is_kst(g, count) && !reduce_order(f, g.s.ext.sums.acc, n) && light(f, g, e, 80, 0) >= 0
    if twice {
        let all = join_open(g, row(f, g, ty))
        let few = join_open(g, 0)
        let lanes = join_open(g, 0)
        edge_pair(g, icmp(g, C_LT(), T_I64(), real(g, count), num(g, 16)), few, lanes)
        join_close(g, few)
        edge_to(g, all, val1(g, reduce_sum(f, g, n, w, c0, op * 4 + 1, ty, count)))
        join_close(g, lanes)
        edge_to(g, all, val1(g, reduce_sum(f, g, n, w, c0, op * 4 + 2, ty, count)))
        out = part(g, join_close(g, all), 0)
        if g.dead == 0 && name == NM_MEAN() { out = put2(g, O_FDIV(), num_rty(ty), real(g, out), put_conv(g, O_SITOF(), num_rty(ty), real(g, count), T_I64())) }
        g.s.ext.sums.name = before
        g.s.ext.sums.less = old
        g.s.w2.n = w
        return val1(g, out)
    }
    let s = if adds { reduce_open(f, g, n, op, ty, count, many > 1, 0) } else { 0 - 1 }
    reduce_loop(f, g, n, w, 0, c0, s)
    g.s.ext.sums.name = before
    g.s.ext.sums.less = old
    out = g.cur.d[c0 + 1]
    if g.dead == 0 && adds {
        let form = su(g, s, SU_FORM())
        out = if form == SF_WHOLE() { whole_close(f, g, s, true) } else if form == SF_LANES() { lanes_close(f, g, s) } else { g.cur.d[su(g, s, SU_CELL())] }
        if name == NM_MEAN() { out = put2(g, O_FDIV(), num_rty(ty), real(g, out), put_conv(g, O_SITOF(), num_rty(ty), real(g, count), T_I64())) }
    }
    g.s.w2.n = w
    if adds {
        slots_back(g, s)
        g.s.ext.sums.on.n = mark
    }
    if name == NM_ARGMIN() || name == NM_ARGMAX() {
        let v = val_new(g, many)
        for j in irange(0, many) { part_set(g, v, j, g.cur.d[c0 + 2 + j]) }
        return v
    }
    return val1(g, out)
}

// One of the two forms of a float sum over one index; what = operator * 4 + how
fn reduce_sum(mut f: Front, mut g: Low, n: int, w: int, c0: int, what: int, ty: int, count: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let mark = acc_mark(g)
    let s = reduce_open(f, g, n, what >> 2, ty, count, false, what & 3)
    cur_set(g, c0, num(g, 0))
    reduce_loop(f, g, n, w, 0, c0, s)
    let out = if g.dead == 1 { 0 - 1 } else if su(g, s, SU_FORM()) == SF_LANES() { lanes_close(f, g, s) } else { g.cur.d[su(g, s, SU_CELL())] }
    slots_back(g, s)
    g.s.ext.sums.on.n = mark
    return out
}

// The loops over the indices from number i on, the last one fastest
fn reduce_loop(mut f: Front, mut g: Low, n: int, w: int, i: int, c0: int, s: int) {
    if g.dead == 1 { return }
    let list = f.ast.b.d[n]
    if i == list_len(f.ast, list) { reduce_round(f, g, n, w, c0, s) ; return }
    let from = g.w.n
    for j in irange(0, 2 + list_len(f.ast, list)) { ints_push(g.w, c0 + j) }
    if s >= 0 {
        let form = su(g, s, SU_FORM())
        if form != SF_LANES() { ints_push(g.w, su(g, s, SU_CELL())) }
        if form == SF_WHOLE() { ints_push(g.w, su(g, s, SU_CELL()) + 1) ; ints_push(g.w, su(g, s, SU_CELL()) + 2) }
    }
    let c = count_open(g, g.s.w2.d[w + 3 * i], g.s.w2.d[w + 3 * i + 1], from)
    // The rounds of a block in a loop of their own
    let cell = g.s.lp.cn.d[c + 2]
    mut ne = 0 - 1
    if s >= 0 && list_len(f.ast, list) == 1 {
        g.s.ext.sums.more = c0 + 1
        ne = nest_open(f, g, n, cell, g.s.w2.d[w + 3 * i], g.s.w2.d[w + 3 * i + 1])
        g.s.ext.sums.more = 0
    }
    let at = g.cur.d[cell]
    g.s.w2.d[w + 3 * i + 2] = at
    let r = var_row(f, g, rnum(f.ast.rf.d[list_at(f.ast, list, i)]))
    g.s.vr.ty.d[r] = TY_INT()
    g.s.vr.pl.d[r] = place_val(g, val1(g, at), row(f, g, TY_INT()), TY_INT())
    reduce_loop(f, g, n, w, i + 1, c0, s)
    if ne < 0 { count_close(g, c) ; return }
    if g.dead == 0 { cur_set(g, cell, iop(g, O_ADD(), T_I64(), g.cur.d[cell], num(g, 1))) }
    nest_close(f, g, n, ne, cell, 0 - 1)
    head_close(g, g.s.lp.cn.d[c + 1])
    join_close(g, g.s.lp.cn.d[c])
    g.s.lp.cn.n = c
}

fn reduce_round(mut f: Front, mut g: Low, n: int, w: int, c0: int, s: int) {
    let name = g.s.ext.sums.name
    let less = g.s.ext.sums.less
    let e = f.ast.c.d[n]
    let ty = ty_after(f, g, e)
    let k = real(g, g.cur.d[c0])
    let two = less < 0 && name != NM_PRODUCT() && s >= 0 && is_float_ty(ty) && is_product(f, g, e)
    if s >= 0 { if su(g, s, SU_FORM()) == SF_LANES() { lanes_round(f, g, s, k) } }
    mut x = 0
    mut y = 0 - 1
    if two {
        x = part(g, ex(f, g, f.ast.b.d[e]), 0)
        y = part(g, ex(f, g, f.ast.c.d[e]), 0)
    } else {
        // e may hold a reduction of its own
        x = part(g, ex(f, g, e), 0)
        if less >= 0 && g.dead == 0 { x = part(g, method_value(f, g, ty, "exp", val1(g, put2(g, O_FSUB(), num_rty(ty), real(g, x), less)), n), 0) }
    }
    if g.dead == 1 { return }
    g.m.pos = n
    let old = g.cur.d[c0 + 1]
    if s >= 0 {
        if su(g, s, SU_FORM()) == SF_WHOLE() { whole_add(f, g, s, x, ty == TY_U64(), false, n) } else { sum_put(g, s, x, y, two, false) }
    }
    else if name == NM_COUNT() { cur_set(g, c0 + 1, iop(g, O_ADD(), T_I64(), old, iun(g, O_ZEXT(), T_I64(), x))) }
    else if name == NM_ANY() { cur_set(g, c0 + 1, iop(g, O_OR(), T_I32(), old, x)) }
    else if name == NM_ALL() { cur_set(g, c0 + 1, iop(g, O_AND(), T_I32(), old, x)) }
    else if name == NM_PRODUCT() { cur_set(g, c0 + 1, ar_exact(f, g, n, OP_MUL(), ty, old, x)) }
    else {
        // The first of equal ones stays, NaN gives way to everything
        let more = ar_cmp(g, if name == NM_MAX() || name == NM_ARGMAX() { OP_GT() } else { OP_LT() }, ty, x, old)
        let none = if is_float_ty(ty) { ar_cmp(g, OP_NE(), ty, old, old) } else { icmp(g, C_EQ(), T_I64(), k, num(g, 0)) }
        let take = iop(g, O_OR(), T_I32(), more, none)
        cur_set(g, c0 + 1, choose(g, take, x, old))
        for j in irange(0, list_len(f.ast, f.ast.b.d[n])) { cur_set(g, c0 + 2 + j, choose(g, take, g.s.w2.d[w + 3 * j + 2], g.cur.d[c0 + 2 + j])) }
    }
    if g.dead == 0 { cur_set(g, c0, iop(g, O_ADD(), T_I64(), k, num(g, 1))) }
}
