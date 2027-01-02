// The last look at a function: rare tests first. `if big && odd { trap }` tests odd only when big holds, in a block that hardly ever runs.
// Nothing that wants loops of one block may come behind it.

// x + a above b, unsigned, for a number b of some size: that is how a range is tested (opt_fits.r)
fn late_far(m: Ir, c: int) -> bool {
    if m.ins.op[c] != O_ICMP() || (m.ins.k[c] & 255) != C_UGT() { return false }
    let b = m.ins.b[c]
    return m.ins.op[b] == O_CONST() && lsr(m.ins.x[b], 32) != 0
}

// The branch t of block b leaves for something rare when condition c holds. The arithmetic at the start of the usual way `no` that waits for no check
// goes in front of the comparison (see late_order)
fn late_before(mut m: Ir, o: Opt, b: int, t: int, c: int, no: int) {
    if n_preds(o.g, no) != 1 || o.g.depth.d[no] != o.g.depth.d[b] { return }
    mut run = ints_new(64)
    mut back = ints_new(64)
    mut v = m.blk.first[no]
    while v >= 0 && run.n < 40 {
        if !late_plain(m, v) && !late_checks(m, v) { break }
        ints_push(run, v)
        v = m.ins.nx[v]
    }
    if late_behind(m, o, run, back) != 0 { return }
    for i in irange(0, run.n) {
        if back.d[i] == 0 {
            ins_unlink(m, run.d[i])
            ins_link_before(m, run.d[i], t)
        }
    }
    let sum = m.ins.a[c]
    if m.ins.op[sum] == O_ADD() && m.ins.blk[sum] == b && one_use(o, sum) {
        ins_unlink(m, sum)
        ins_link_before(m, sum, t)
    }
    if m.ins.blk[c] == b && one_use(o, c) {
        ins_unlink(m, c)
        ins_link_before(m, c, t)
    }
}

fn late_split(mut m: Ir, mut o: Opt, b: int) -> bool {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() || o.g.depth.d[b] == 0 { return false }
    let both = m.ins.a[t]
    let yes = m.ins.b[t]
    let no = m.ins.c[t]
    if m.ins.op[both] != O_AND() || yes == no || !one_use(o, both) || has_phis(m, yes) { return false }
    let first = if late_far(m, m.ins.a[both]) { m.ins.a[both] } else { m.ins.b[both] }
    let then = if first == m.ins.a[both] { m.ins.b[both] } else { m.ins.a[both] }
    if !late_far(m, first) || m.ins.op[then] != O_ICMP() { return false }
    let n = blk_new(m)
    blk_place_after(m, n, b)
    m.blk.facts[n] = LF_RARE()
    m.cur = n
    m.pos = m.ins.pos[t]
    // Made again here, with the bits it looks at, so that the common way does without them
    mut part = m.ins.a[then]
    if m.ins.op[part] == O_AND() { part = emit(m, O_AND(), m.ins.ty[part], m.ins.a[part], m.ins.b[part], 0 - 1, 0, 0) }
    let again = emit(m, O_ICMP(), T_I32(), part, m.ins.b[then], 0 - 1, 0, m.ins.k[then])
    ir_br(m, again, yes, no)
    m.ins.a[t] = first
    m.ins.b[t] = n
    mut v = m.blk.first[no]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        phi_add(m, v, n, phi_on(m, v, b))
        v = m.ins.nx[v]
    }
    ins_remove(m, both)
    if m.ops.flags[O_NO_RECORDS()] != 0 { late_before(m, o, b, t, first, no) }
    return true
}

// ---- four bytes that are written next to each other ----------------------------------------------------------------
// The processor finishes two writes in a cycle, of a byte as of a word. Four writes of bytes to a, a + 1, a + 2, a + 3 in one block become one
// write of a word where the last of them stands, when nothing between them reads or writes these places.
fn late_is_byte(m: Ir, v: int) -> bool { return m.ins.op[v] == O_STORE() && (m.ins.k[v] & 15) <= M_I8() && !is_constant(m, m.ins.c[v]) }

// The four writes that begin with s, sorted by place, in `at`; the answer is the last of them in the block, or -1
fn late_four(m: Ir, mut o: Opt, s: int, mut at: Ints) -> int {
    ints_fill(at, 7, 0 - 1)
    at.d[3] = s
    mut low = 3
    mut high = 3
    mut n = 1
    mut v = m.ins.nx[s]
    mut steps = 0
    while v >= 0 && steps < 60 {
        let op = m.ins.op[v]
        mut mine = false
        if late_is_byte(m, v) && (m.ins.k[v] >> 4) == (m.ins.k[s] >> 4) {
            ad_between(m, o, v, s)
            let far = o.gv.rest
            if ad_known(o) && far >= 0 - 3 && far <= 3 {
                if at.d[3 + far] >= 0 { return 0 - 1 }
                at.d[3 + far] = v
                low = min2(low, 3 + far)
                high = max2(high, 3 + far)
                if high - low > 3 { return 0 - 1 }
                n += 1
                mine = true
                if n == 4 { return v }
            }
        }
        if !mine {
            if op == O_CHKIDX() || op == O_CHK() || (op == O_LOAD() && (m.ins.k[v] & MF_RO()) != 0) {
                // A check may come before writes that stand in front of it, and nobody writes what is marked
            } else if op == O_LOAD() || op == O_STORE() {
                for i in irange(0, 7) { if at.d[i] >= 0 { if !no_alias(m, o, at.d[i], v) { return 0 - 1 } } }
            } else if !removable(m, v) || op_is_call(op) || lp_effect(m, v) != 0 { return 0 - 1 }
        }
        v = m.ins.nx[v]
        steps += 1
    }
    return 0 - 1
}

// The value of a byte that is written, as an i32; clean = nothing may stand above its eight bits
fn late_byte(mut m: Ir, at: int, s: int, clean: bool) -> int {
    mut x = m.ins.c[s]
    let pure = m.ins.op[x] == O_LOAD() && (m.ins.k[x] & 15) == M_U8()
    if m.ins.ty[x] != T_I32() { x = put_in(m, at, O_TRUNC(), T_I32(), x, 0 - 1, 0, 0) }
    if !pure && clean { x = put_in(m, at, O_AND(), T_I32(), x, put_number(m, at, T_I32(), 255), 0, 0) }
    return x
}

fn late_pair(mut m: Ir, at: int, low: int, high: int, by: int) -> int {
    let up = put_in(m, at, O_SHL(), T_I32(), high, put_number(m, at, T_I32(), by), 0, 0)
    return put_in(m, at, O_OR(), T_I32(), low, up, 0, 0)
}

fn late_word(mut m: Ir, mut o: Opt, s: int, mut at: Ints) -> bool {
    let last = late_four(m, o, s, at)
    if last < 0 { return false }
    mut i = 0
    while at.d[i] < 0 { i += 1 }
    let first = at.d[i]
    m.pos = m.ins.pos[last]
    let a = late_byte(m, last, first, true)
    let b = late_byte(m, last, at.d[i + 1], true)
    let c = late_byte(m, last, at.d[i + 2], true)
    let d = late_byte(m, last, at.d[i + 3], false)
    let x = late_pair(m, last, late_pair(m, last, a, b, 8), late_pair(m, last, c, d, 8), 16)
    let w = put_in(m, last, O_STORE(), 0, m.ins.a[first], m.ins.b[first], m.ins.x[first], m.ins.k[first] - (m.ins.k[first] & 15) + M_I32())
    m.ins.c[w] = x
    for j in irange(0, 4) { ins_remove(m, at.d[i + j]) }
    return true
}

fn late_words(mut m: Ir, mut o: Opt, b: int, mut at: Ints) -> bool {
    mut any = false
    mut v = m.blk.first[b]
    while v >= 0 {
        // What follows v may go, v itself goes only when all four do
        let back = m.ins.pv[v]
        if late_is_byte(m, v) { if late_word(m, o, v, at) {
            any = true
            v = if back >= 0 { back } else { m.blk.first[b] }
        } }
        v = m.ins.nx[v]
    }
    return any
}

// Is v read from a place that was computed from something else that was read? No vector does that
fn late_from_table(m: Ir, v: int, deep: int) -> bool {
    let op = m.ins.op[v]
    if op == O_LOAD() { return deep > 0 || (m.ins.b[v] >= 0 && late_from_table(m, m.ins.b[v], 1)) || late_from_table(m, m.ins.a[v], 1) }
    if deep > 6 || op == O_PHI() || op_is_call(op) || m.ops.shape[op] > 3 { return false }
    for i in irange(0, n_uses(m, v)) { if late_from_table(m, use_at(m, v, i), if deep == 0 { 0 } else { deep + 1 }) { return true } }
    return false
}

// Writes of bytes from a table, before the function becomes a part of others: there nobody knows any more that the table stays as it is
fn early_words(mut m: Ir, mut o: Opt) -> bool {
    mut any = false
    mut at = ints_new(8)
    gv_open_slots(m, o)
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        mut tables = 0
        mut v = m.blk.first[b]
        while v >= 0 && o.g.depth.d[b] > 0 {
            if late_is_byte(m, v) { if late_from_table(m, m.ins.c[v], 0) { tables += 1 } }
            v = m.ins.nx[v]
        }
        if tables > 3 { if late_words(m, o, b, at) { any = true } }
    }
    return any
}

// ---- sums whose last addend decides how fast a loop goes ---------------------------------------------------------------------
// In a loop of one block some values wait for the round before. A wrapping sum of three and more numbers is added in the order in which its
// addends are ready: what waits longest comes last, and every round is shorter by the additions that stood behind it.
// time[v] = cycles from the start of the round until v is there, -1 = v does not wait for the round before
fn late_time(m: Ir, time: Ints, b: int, v: int) -> int {
    if v < 0 || v >= time.n { return 0 - 1 }
    return if m.ins.blk[v] == b { time.d[v] } else { 0 - 1 }
}

fn late_wait(m: Ir, time: Ints, b: int, v: int) -> int {
    if m.ins.op[v] == O_PHI() {
        for i in irange(0, m.ins.b[v]) {
            let x = use_at(m, v, i)
            // A counter runs ahead of everything else
            if m.ins.blk[x] == b && m.ins.op[x] == O_ADD() && m.ins.a[x] == v && is_constant(m, m.ins.b[x]) { return 0 - 1 }
        }
        return 0
    }
    mut last = 0 - 1
    for i in irange(0, n_uses(m, v)) { last = max2(last, late_time(m, time, b, use_at(m, v, i))) }
    return if last < 0 { last } else { last + un_latency(m.ins.op[v]) }
}

// The addends of the sum r in the list `leaf`, the additions inside of it in `gone`
fn late_leaves(m: Ir, o: Opt, r: int, b: int, mut leaf: Ints, mut gone: Ints) -> bool {
    leaf.n = 0
    gone.n = 0
    ints_push(leaf, m.ins.a[r])
    ints_push(leaf, m.ins.b[r])
    mut i = 0
    while i < leaf.n {
        let x = leaf.d[i]
        if m.ins.op[x] == O_ADD() && m.ins.ty[x] == m.ins.ty[r] && m.ins.blk[x] == b && one_use(o, x) {
            ints_push(gone, x)
            leaf.d[i] = m.ins.a[x]
            ints_push(leaf, m.ins.b[x])
            if leaf.n > 12 { return false }
        } else { i += 1 }
    }
    return leaf.n > 2
}

// Does r only add products to its own value of the round before, in fewer cycles than the instructions of the round take anyway? Then the loop does not
// wait for it, and in another order two products would be added to each other, which costs an instruction: one multiplies and adds to a sum
fn late_is_short(m: Ir, o: Opt, r: int, b: int, leaf: Ints) -> bool {
    mut own = false
    mut products = 0
    for i in irange(0, leaf.n) {
        let x = leaf.d[i]
        if m.ins.op[x] == O_MUL() && one_use(o, x) { products += 1 }
        if m.ins.op[x] == O_PHI() && m.ins.blk[x] == b && one_use(o, x) { for j in irange(0, m.ins.b[x]) { if use_at(m, x, j) == r { own = true } } }
    }
    if !own || products < 2 { return false }
    mut n = 0
    mut v = m.blk.first[b]
    while v >= 0 && n <= 8 * leaf.n {
        n += 1
        v = m.ins.nx[v]
    }
    return n > 8 * leaf.n
}

fn late_sum(mut m: Ir, o: Opt, r: int, b: int, mut time: Ints, mut leaf: Ints, mut gone: Ints) -> bool {
    if !late_leaves(m, o, r, b, leaf, gone) || late_is_short(m, o, r, b, leaf) { return false }
    // The two that are ready first are added, again and again. First only how long that takes
    mut when = ints_new(16)
    for i in irange(0, leaf.n) { ints_push(when, late_time(m, time, b, leaf.d[i])) }
    mut write = false
    mut pass = 0
    while pass < 2 {
        mut n = leaf.n
        while n > 1 {
            mut i = 0
            for j in irange(1, n) { if when.d[j] < when.d[i] { i = j } }
            mut k = if i == 0 { 1 } else { 0 }
            for j in irange(0, n) { if j != i && when.d[j] < when.d[k] { k = j } }
            let t = if when.d[k] < 0 { 0 - 1 } else { when.d[k] + 1 }
            let low = min2(i, k)
            let high = max2(i, k)
            if write {
                if n == 2 {
                    m.ins.a[r] = leaf.d[low]
                    m.ins.b[r] = leaf.d[high]
                } else { leaf.d[low] = put_in(m, r, O_ADD(), m.ins.ty[r], leaf.d[low], leaf.d[high], 0, 0) }
                leaf.d[high] = leaf.d[n - 1]
            }
            when.d[low] = t
            when.d[high] = when.d[n - 1]
            n -= 1
        }
        if write || when.d[0] >= time.d[r] { break }
        time.d[r] = when.d[0]
        when.n = 0
        for i in irange(0, leaf.n) { ints_push(when, late_time(m, time, b, leaf.d[i])) }
        write = true
        pass += 1
    }
    if !write { return false }
    for i in irange(0, gone.n) { ins_remove(m, gone.d[i]) }
    return true
}

// `time` is as long as the module and -1 everywhere between two calls: one table (o.time) for all loops of all functions
fn late_sums(mut m: Ir, o: Opt, b: int, mut time: Ints) -> bool {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() || (m.ins.b[t] != b && m.ins.c[t] != b) { return false }
    ints_to(time, m.ins.n, 0 - 1)
    mut timed = ints_new(16)
    mut leaf = ints_new(16)
    mut gone = ints_new(16)
    mut any = false
    mut v = m.blk.first[b]
    while v >= 0 {
        if v < time.n {
            ints_push(timed, v)
            time.d[v] = late_wait(m, time, b, v)
            if m.ins.op[v] == O_ADD() && time.d[v] > 1 && m.ins.ty[v] <= T_I64() && !late_is_inner(m, o, v, b) { if late_sum(m, o, v, b, time, leaf, gone) { any = true } }
        }
        v = m.ins.nx[v]
    }
    for i in irange(0, timed.n) { time.d[timed.d[i]] = 0 - 1 }
    return any
}

// Is v only a part of a longer sum in this block?
fn late_is_inner(m: Ir, o: Opt, v: int, b: int) -> bool {
    if !one_use(o, v) { return false }
    mut w = m.ins.nx[v]
    while w >= 0 {
        for i in irange(0, n_uses(m, w)) { if use_at(m, w, i) == v { return m.ins.op[w] == O_ADD() && m.ins.ty[w] == m.ins.ty[v] } }
        w = m.ins.nx[w]
    }
    return false
}

// ---- numbers that the loop itself has written a few rounds before ------------------------------------------------------------
// w[i] = … w[i - 2] …: the way through memory costs as much as the arithmetic. In a loop of one block with constant ends whose only write is
// that of w[i], the last numbers written stay in registers: one phi for each round of distance, filled from memory in front of the loop.
fn late_far_back() -> int { return 3 }

// The other way into block b, which goes back to itself; -1 = there are several
fn late_door(m: Ir, b: int) -> int {
    let p = m.blk.first[b]
    if p < 0 { return 0 - 1 }
    if m.ins.op[p] != O_PHI() || m.ins.b[p] != 2 { return 0 - 1 }
    let x = m.pool.d[m.ins.a[p]]
    let y = m.pool.d[m.ins.a[p] + 2]
    if x == b { return y }
    return if y == b { x } else { 0 - 1 }
}

// v = base + offset with a constant offset; a constant has the base -1
fn late_base(m: Ir, v: int) -> int {
    if is_constant(m, v) { return 0 - 1 }
    return if m.ins.op[v] == O_ADD() && is_constant(m, m.ins.b[v]) { m.ins.a[v] } else { v }
}
fn late_offset(m: Ir, v: int) -> int {
    if is_constant(m, v) { return m.ins.x[v] }
    return if m.ins.op[v] == O_ADD() && is_constant(m, m.ins.b[v]) { m.ins.x[m.ins.b[v]] } else { 0 }
}

fn late_memory(mut m: Ir, mut o: Opt, b: int) -> bool {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() || m.ins.b[t] != b || m.ins.c[t] == b { return false }
    let door = late_door(m, b)
    if door < 0 { return false }
    // Who comes through the door goes through the loop: what the loop reads may be read there
    if m.ins.op[m.blk.last[door]] != O_JMP() { return false }
    // The only write, and nothing else that touches memory but loads
    mut s = 0 - 1
    mut v = m.blk.first[b]
    while v >= 0 {
        let op = m.ins.op[v]
        if op == O_STORE() {
            if s >= 0 { return false }
            s = v
        } else if op != O_LOAD() && v != t && (!removable(m, v) || op_is_call(op) || lp_effect(m, v) != 0) { return false }
        v = m.ins.nx[v]
    }
    if s < 0 { return false }
    // What moves is the index, or the address itself
    let moves = m.ins.b[s] < 0
    let i = if moves { m.ins.a[s] } else { m.ins.b[s] }
    let k = m.ins.k[s] & 255
    if (k & 15) != M_I32() && (k & 15) != M_U32() && (k & 15) != M_I64() { return false }
    if m.ins.op[i] != O_PHI() || m.ins.blk[i] != b || m.ins.ty[i] != T_I64() || (!moves && m.ins.blk[m.ins.a[s]] == b) { return false }
    // It goes by constant steps, and the number of rounds is a constant
    let next = phi_on(m, i, b)
    let from = phi_on(m, i, door)
    if m.ins.op[next] != O_ADD() || m.ins.a[next] != i || !is_constant(m, m.ins.b[next]) { return false }
    let step = m.ins.x[m.ins.b[next]]
    let test = m.ins.a[t]
    if step < 1 || step > 64 || m.ins.op[test] != O_ICMP() || m.ins.a[test] != next || m.ins.blk[m.ins.b[test]] == b { return false }
    let cc = m.ins.k[test] & 255
    let end = m.ins.b[test]
    if (cc != C_LT() && cc != C_NE()) || late_base(m, from) != late_base(m, end) || (moves && cc != C_NE()) { return false }
    let way = late_offset(m, end) - late_offset(m, from)
    if way <= 0 || way > 1 << 40 || way % step != 0 { return false }
    let far = if moves { step } else { step << (k >> 4) }
    mut any = false
    v = m.blk.first[b]
    while v >= 0 {
        let after = m.ins.nx[v]
        if m.ins.op[v] == O_LOAD() && (m.ins.k[v] & 240) == (k & 240) && m.ins.a[v] == m.ins.a[s] && m.ins.b[v] == m.ins.b[s] && m.ins.ty[v] == m.ins.ty[m.ins.c[s]] {
            let same = (m.ins.k[v] & 15) == (k & 15) || (m.ins.ty[v] == T_I32() && ((m.ins.k[v] & 15) == M_I32() || (m.ins.k[v] & 15) == M_U32()) && (k & 15) != M_I64())
            let back = m.ins.x[s] - m.ins.x[v]
            if same && back > 0 && back % far == 0 && back / far <= late_far_back() && way / step >= back / far {
                known_early(o, m, v)
                late_from_registers(m, v, s, b, door, back / far, far)
                any = true
            }
        }
        v = after
    }
    return any
}

fn late_from_registers(mut m: Ir, v: int, s: int, b: int, door: int, rounds: int, far: int) {
    let moves = m.ins.b[v] < 0
    let from = phi_on(m, if moves { m.ins.a[v] } else { m.ins.b[v] }, door)
    mut value = m.ins.c[s]
    mut p = 0 - 1
    // The youngest first: it takes what is written now, the next one what the youngest held
    for r in irange(0, rounds) {
        let x = put_in(m, m.blk.last[door], O_LOAD(), m.ins.ty[v], if moves { from } else { m.ins.a[v] }, if moves { 0 - 1 } else { from }, m.ins.x[v] + (rounds - 1 - r) * far, m.ins.k[v])
        p = ins_free(m, O_PHI(), m.ins.ty[v], m.pool.n, 0, 0 - 1, 0, 0)
        ins_link_before(m, p, m.blk.first[b])
        phi_add(m, p, door, x)
        phi_add(m, p, b, value)
        value = p
    }
    ins_remove(m, v)
    replace_with(m, v, p)
}

// ---- a store that is done whether it is wanted or not -----------------------------------------------------------------------
// if c { if len < cap { p[len] = x; len += 1 } else { grow … } }     the processor guesses c, and with changing data it guesses wrong
// if len < cap { p[len] = x; len += c } else { if c { grow … } }     the place behind the end of a list is free (MF_FREE), so nothing depends on c
//
// b: br c, room, on     room: br len < cap, put, grow     put: phis, the store, len + 1, jmp on
fn late_store_blocks(m: Ir, o: Opt, b: int) -> int {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() || o.g.depth.d[b] == 0 { return 0 - 1 }
    let room = m.ins.b[t]
    let on = m.ins.c[t]
    if room == on || room == b || on == b || has_phis(m, room) || n_preds(o.g, room) != 1 { return 0 - 1 }
    let w = m.blk.last[room]
    if m.ins.op[w] != O_BR() { return 0 - 1 }
    let put = m.ins.b[w]
    let grow = m.ins.c[w]
    if put == grow || put == on || grow == on || put == b || m.ins.op[m.blk.last[put]] != O_JMP() || m.ins.b[m.blk.last[put]] != on || has_phis(m, grow) { return 0 - 1 }
    if !late_is_light(m, room, false) || !late_is_light(m, put, true) { return 0 - 1 }
    // Behind the store the values are the old ones, those of `put`, or old + 1
    mut p = m.blk.first[on]
    while p >= 0 && m.ins.op[p] == O_PHI() {
        if m.ins.ty[p] > T_I64() && phi_on(m, p, b) != late_through(m, phi_on(m, p, put), put, room) { return 0 - 1 }
        p = m.ins.nx[p]
    }
    return put
}

// Few instructions that may be done in vain; store = with exactly one store into a free place
fn late_is_light(m: Ir, b: int, store: bool) -> bool {
    mut n = 0
    mut stores = 0
    mut v = m.blk.first[b]
    while v != m.blk.last[b] {
        let op = m.ins.op[v]
        if op == O_STORE() {
            if (m.ins.k[v] & MF_FREE()) == 0 { return false }
            stores += 1
        } else if op != O_PHI() {
            if !removable(m, v) || op_is_call(op) || lp_effect(m, v) != 0 || un_latency(op) > 3 { return false }
            n += 1
        }
        v = m.ins.nx[v]
    }
    return n <= 6 && stores == b2i(store)
}

// What v is in block `put` when it is entered from `room`
fn late_through(m: Ir, v: int, put: int, room: int) -> int {
    return if v >= 0 && m.ins.op[v] == O_PHI() && m.ins.blk[v] == put { phi_on(m, v, room) } else { v }
}

fn late_store(mut m: Ir, mut o: Opt, b: int) -> bool {
    let put = late_store_blocks(m, o, b)
    if put < 0 { return false }
    let t = m.blk.last[b]
    let c = m.ins.a[t]
    let room = m.ins.b[t]
    let on = m.ins.c[t]
    let w = m.blk.last[room]
    let grow = m.ins.c[w]
    // What `room` computes comes in front of the jump of b
    mut v = m.blk.first[room]
    while v != w {
        let after = m.ins.nx[v]
        ins_unlink(m, v)
        ins_link_before(m, v, t)
        v = after
    }
    m.pos = m.ins.pos[t]
    let fast = blk_new(m)
    blk_place_after(m, fast, b)
    m.cur = fast
    ir_jmp(m, on)
    let end = m.blk.last[fast]
    // A copy of `put` for the case that there is room
    mut copies = ints_new(16)
    v = m.blk.first[put]
    while v != m.blk.last[put] {
        if m.ins.op[v] != O_PHI() {
            let q = copy_ins(m, v)
            ins_link_before(m, q, end)
            for i in irange(0, n_uses(m, q)) {
                let u = use_at(m, q, i)
                if u >= 0 { set_use(m, q, i, late_copied(m, copies, late_through(m, u, put, room))) }
            }
            ints_push(copies, v)
            ints_push(copies, q)
        }
        v = m.ins.nx[v]
    }
    mut one = 0 - 1
    mut p = m.blk.first[on]
    while p >= 0 && m.ins.op[p] == O_PHI() {
        let no = phi_on(m, p, b)
        let yes = late_copied(m, copies, late_through(m, phi_on(m, p, put), put, room))
        mut x = no
        if yes != no {
            if m.ins.op[yes] == O_ADD() && m.ins.a[yes] == no && m.ins.ty[p] == T_I64() && is_constant(m, m.ins.b[yes]) && m.ins.x[m.ins.b[yes]] == 1 && m.ins.op[c] == O_ICMP() {
                if one < 0 { one = put_in(m, end, O_ZEXT(), T_I64(), c, 0 - 1, 0, 0) }
                x = put_in(m, end, O_ADD(), T_I64(), no, one, 0, 0)
            } else {
                x = ins_free(m, O_SELECT(), m.ins.ty[p], c, yes, no, 0, 0)
                ins_link_before(m, x, end)
            }
        }
        // The way from b goes through `room` now
        phi_move(m, p, b, room)
        phi_add(m, p, fast, x)
        p = m.ins.nx[p]
    }
    p = m.blk.first[put]
    while p >= 0 && m.ins.op[p] == O_PHI() {
        phi_without(m, p, room)
        p = m.ins.nx[p]
    }
    // b asks for room, `room` asks c
    let full = m.ins.a[w]
    m.ins.a[t] = full
    m.ins.b[t] = fast
    m.ins.c[t] = room
    m.ins.a[w] = c
    m.ins.b[w] = grow
    m.ins.c[w] = on
    m.blk.facts[room] = LF_RARE()
    return true
}
fn late_copied(m: Ir, copies: Ints, v: int) -> int {
    mut i = 0
    while i < copies.n {
        if copies.d[i] == v { return copies.d[i + 1] }
        i += 2
    }
    return v
}
fn phi_move(mut m: Ir, v: int, from: int, to: int) {
    for i in irange(0, m.ins.b[v]) { if m.pool.d[m.ins.a[v] + 2 * i] == from { m.pool.d[m.ins.a[v] + 2 * i] = to } }
}
fn phi_without(mut m: Ir, v: int, from: int) {
    mut k = 0
    let at = m.ins.a[v]
    for i in irange(0, m.ins.b[v]) {
        if m.pool.d[at + 2 * i] != from {
            m.pool.d[at + 2 * k] = m.pool.d[at + 2 * i]
            m.pool.d[at + 2 * k + 1] = m.pool.d[at + 2 * i + 1]
            k += 1
        }
    }
    m.ins.b[v] = k
}

// Is there a store into a free place inside of a loop?
fn has_free(m: Ir, o: Opt) -> bool {
    if m.bad != 0 { return false }
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        mut v = if o.g.depth.d[b] > 0 { m.blk.first[b] } else { 0 - 1 }
        while v >= 0 {
            if m.ins.op[v] == O_STORE() && (m.ins.k[v] & MF_FREE()) != 0 { return true }
            v = m.ins.nx[v]
        }
    }
    return false
}

// Before everything else in the last look, because it makes blocks; the graph is built anew behind it
fn late_stores(mut m: Ir, mut o: Opt) -> bool {
    for i in irange(0, o.g.order.n) { if late_store(m, o, o.g.order.d[i]) { return true } }
    return false
}

// Inline overlap-safe fast path for dynamic O_MCOPY inside loops: <= 32 bytes without calling memmove
fn late_mcopy_one(mut m: Ir, v: int) -> bool {
    let dst = m.ins.a[v]
    let src = m.ins.b[v]
    let n = m.ins.c[v]
    if is_constant(m, n) || m.ins.ty[n] != T_I64() { return false }
    let b = m.ins.blk[v]
    let pos = m.ins.pos[v]
    let next = split_after(m, v)
    ins_remove(m, v)
    let b_sm = blk_new(m) ; blk_place_after(m, b_sm, b)
    let b16 = blk_new(m) ; blk_place_after(m, b16, b_sm)
    let b_t8 = blk_new(m) ; blk_place_after(m, b_t8, b16)
    let b8 = blk_new(m) ; blk_place_after(m, b8, b_t8)
    let b_t4 = blk_new(m) ; blk_place_after(m, b_t4, b8)
    let b4 = blk_new(m) ; blk_place_after(m, b4, b_t4)
    let b_t1 = blk_new(m) ; blk_place_after(m, b_t1, b4)
    let b1 = blk_new(m) ; blk_place_after(m, b1, b_t1)
    let big = blk_new(m) ; blk_place_after(m, big, b1)
    m.blk.facts[big] = LF_RARE()
    m.pos = pos
    // b: if n <=u 32 goto b_sm else goto big
    m.cur = b
    let c32 = ir_const(m, T_I64(), 32)
    ir_br(m, emit(m, O_ICMP(), T_I32(), n, c32, 0 - 1, 0, C_ULE() + (T_I64() << 8)), b_sm, big)
    // b_sm: if n >=u 16 goto b16 else goto b_t8
    m.cur = b_sm
    let c16 = ir_const(m, T_I64(), 16)
    ir_br(m, emit(m, O_ICMP(), T_I32(), n, c16, 0 - 1, 0, C_UGE() + (T_I64() << 8)), b16, b_t8)
    // b16: 16..32 bytes, two overlapping vector loads then two stores
    m.cur = b16
    let off16 = emit(m, O_SUB(), T_I64(), n, c16, 0 - 1, 0, 0)
    let s16 = emit(m, O_ADD(), T_I64(), src, off16, 0 - 1, 0, 0)
    let d16 = emit(m, O_ADD(), T_I64(), dst, off16, 0 - 1, 0, 0)
    let v0 = emit(m, O_LOAD(), T_V(), src, 0 - 1, 0 - 1, 0, M_V())
    let v1 = emit(m, O_LOAD(), T_V(), s16, 0 - 1, 0 - 1, 0, M_V())
    emit(m, O_STORE(), T_NONE(), dst, 0 - 1, v0, 0, M_V())
    emit(m, O_STORE(), T_NONE(), d16, 0 - 1, v1, 0, M_V())
    ir_jmp(m, next)
    // b_t8: if n >=u 8 goto b8 else goto b_t4
    m.cur = b_t8
    let c8 = ir_const(m, T_I64(), 8)
    ir_br(m, emit(m, O_ICMP(), T_I32(), n, c8, 0 - 1, 0, C_UGE() + (T_I64() << 8)), b8, b_t4)
    // b8: 8..15 bytes
    m.cur = b8
    let off8 = emit(m, O_SUB(), T_I64(), n, c8, 0 - 1, 0, 0)
    let s8 = emit(m, O_ADD(), T_I64(), src, off8, 0 - 1, 0, 0)
    let d8 = emit(m, O_ADD(), T_I64(), dst, off8, 0 - 1, 0, 0)
    let q0 = emit(m, O_LOAD(), T_I64(), src, 0 - 1, 0 - 1, 0, M_I64())
    let q1 = emit(m, O_LOAD(), T_I64(), s8, 0 - 1, 0 - 1, 0, M_I64())
    emit(m, O_STORE(), T_NONE(), dst, 0 - 1, q0, 0, M_I64())
    emit(m, O_STORE(), T_NONE(), d8, 0 - 1, q1, 0, M_I64())
    ir_jmp(m, next)
    // b_t4: if n >=u 4 goto b4 else goto b_t1
    m.cur = b_t4
    let c4 = ir_const(m, T_I64(), 4)
    ir_br(m, emit(m, O_ICMP(), T_I32(), n, c4, 0 - 1, 0, C_UGE() + (T_I64() << 8)), b4, b_t1)
    // b4: 4..7 bytes
    m.cur = b4
    let off4 = emit(m, O_SUB(), T_I64(), n, c4, 0 - 1, 0, 0)
    let s4 = emit(m, O_ADD(), T_I64(), src, off4, 0 - 1, 0, 0)
    let d4 = emit(m, O_ADD(), T_I64(), dst, off4, 0 - 1, 0, 0)
    let w0 = emit(m, O_LOAD(), T_I32(), src, 0 - 1, 0 - 1, 0, M_U32())
    let w1 = emit(m, O_LOAD(), T_I32(), s4, 0 - 1, 0 - 1, 0, M_U32())
    emit(m, O_STORE(), T_NONE(), dst, 0 - 1, w0, 0, M_U32())
    emit(m, O_STORE(), T_NONE(), d4, 0 - 1, w1, 0, M_U32())
    ir_jmp(m, next)
    // b_t1: if n >=u 1 goto b1 else goto next
    m.cur = b_t1
    let c1 = ir_const(m, T_I64(), 1)
    ir_br(m, emit(m, O_ICMP(), T_I32(), n, c1, 0 - 1, 0, C_UGE() + (T_I64() << 8)), b1, next)
    // b1: 1..3 bytes
    m.cur = b1
    let mid = emit(m, O_SHR(), T_I64(), n, c1, 0 - 1, 0, 0)
    let last = emit(m, O_SUB(), T_I64(), n, c1, 0 - 1, 0, 0)
    let sm = emit(m, O_ADD(), T_I64(), src, mid, 0 - 1, 0, 0)
    let sl = emit(m, O_ADD(), T_I64(), src, last, 0 - 1, 0, 0)
    let dm = emit(m, O_ADD(), T_I64(), dst, mid, 0 - 1, 0, 0)
    let dl = emit(m, O_ADD(), T_I64(), dst, last, 0 - 1, 0, 0)
    let x0 = emit(m, O_LOAD(), T_I32(), src, 0 - 1, 0 - 1, 0, M_U8())
    let x1 = emit(m, O_LOAD(), T_I32(), sm, 0 - 1, 0 - 1, 0, M_U8())
    let x2 = emit(m, O_LOAD(), T_I32(), sl, 0 - 1, 0 - 1, 0, M_U8())
    emit(m, O_STORE(), T_NONE(), dst, 0 - 1, x0, 0, M_U8())
    emit(m, O_STORE(), T_NONE(), dm, 0 - 1, x1, 0, M_U8())
    emit(m, O_STORE(), T_NONE(), dl, 0 - 1, x2, 0, M_U8())
    ir_jmp(m, next)
    // big: fallback to memmove
    m.cur = big
    emit(m, O_MCOPY(), T_NONE(), dst, src, n, 0, 0)
    ir_jmp(m, next)
    return true
}

// ---- two adjacent byte loads become one 16-bit load ----------------------------------------------------------------
// Two M_U8 loads at off and off + 1 with the same base/index and no intervening aliasing store or trap become one M_U16 load
// followed by `and #255` and `shr #8`. Reads the exact same two bytes (little-endian).
fn late_pair_loads(mut m: Ir, mut o: Opt, b: int) -> bool {
    mut any = false
    mut v = m.blk.first[b]
    while v >= 0 {
        mut next = m.ins.nx[v]
        if m.ins.op[v] == O_LOAD() && (m.ins.k[v] & 15) == M_U8() && (m.ins.k[v] & MF_ANY()) == 0 {
            mut found = 0 - 1
            mut w = m.ins.nx[v]
            mut steps = 0
            while w >= 0 && steps < 48 {
                let ow = m.ins.op[w]
                if ow == O_LOAD() && (m.ins.k[w] & 15) == M_U8() && (m.ins.k[w] & MF_ANY()) == 0 && ((m.ins.k[v] ^ m.ins.k[w]) & 240) == 0 && m.ins.a[v] == m.ins.a[w] && m.ins.b[v] == m.ins.b[w] {
                    let d = m.ins.x[w] - m.ins.x[v]
                    if d == 1 || d == 0 - 1 {
                        found = w
                        break
                    }
                }
                if ow == O_STORE() {
                    if !no_alias(m, o, w, v) { break }
                    let d = m.ins.x[w] - m.ins.x[v]
                    if m.ins.a[w] == m.ins.a[v] && m.ins.b[w] == m.ins.b[v] && d >= 0 - 8 && d <= 8 { break }
                } else if ow == O_CHKIDX() || ow == O_CHK() || ow == O_TRAP() || ow == O_UNREACH() || ow == O_MCOPY() || ow == O_MFILL() || op_is_call(ow) || (lp_effect(m, w) & (EF_WRITES() + EF_BARRIER())) != 0 {
                    break
                }
                w = m.ins.nx[w]
                steps += 1
            }
            if found >= 0 {
                let lo = if m.ins.x[v] < m.ins.x[found] { v } else { found }
                let hi = if lo == v { found } else { v }
                if next == found { next = m.ins.nx[found] }
                let flags = (m.ins.k[lo] & 240) + (m.ins.k[v] & m.ins.k[found] & (MF_RO() + MF_NT())) + M_U16()
                m.pos = m.ins.pos[lo]
                let pair = put_in(m, v, O_LOAD(), T_I32(), m.ins.a[lo], m.ins.b[lo], m.ins.x[lo], flags)
                mut lo_val = put_in(m, v, O_AND(), T_I32(), pair, put_number(m, v, T_I32(), 255), 0, 0)
                mut hi_val = put_in(m, v, O_SHR(), T_I32(), pair, put_number(m, v, T_I32(), 8), 0, 0)
                if m.ins.ty[lo] == T_I64() { lo_val = put_in(m, v, O_ZEXT(), T_I64(), lo_val, 0 - 1, 0, 0) }
                if m.ins.ty[hi] == T_I64() { hi_val = put_in(m, v, O_ZEXT(), T_I64(), hi_val, 0 - 1, 0, 0) }
                m.ins.fwd[lo] = lo_val
                m.ins.fwd[hi] = hi_val
                ins_remove(m, v)
                ins_remove(m, found)
                any = true
            }
        }
        v = next
    }
    return any
}

// ---- sink loop-invariant dead stores to private stack slots ---------------------------------------------------------
// For an innermost loop with a single exit block (whose sole predecessor is the latch) and no calls/barriers, any O_STORE to a
// constant offset of a non-escaping O_SLOT that dominates the latch and does not alias any load or other store inside the loop
// can be sunk to the loop exit block.
fn late_sink_slot_stores(mut m: Ir, mut o: Opt) -> bool {
    lp_table(o.g, m)
    if o.g.w.t.n == 0 { return false }
    mut any = false
    mut cands = ints_new(16)
    mut r = 0
    while r < o.g.w.t.n {
        mut inner = true
        mut q = 0
        while q < o.g.w.t.n {
            if o.g.w.t.up.d[q] == r { inner = false ; break }
            q += 1
        }
        let latch = o.g.w.t.latch.d[r]
        if !inner || latch < 0 || !lp_one_exit(o.g, m, r) {
            r += 1
            continue
        }
        let exit = ve_exit(m, o.g, r)
        if exit < 0 || n_preds(o.g, exit) != 1 || pred_at(o.g, exit, 0) != latch {
            r += 1
            continue
        }
        mut safe = true
        cands.n = 0
        mut i = 0
        while i < o.g.w.t.count.d[r] && safe {
            let b = lp_block(o.g.w.t, r, i)
            mut v = m.blk.first[b]
            while v >= 0 {
                let op = m.ins.op[v]
                if op_is_call(op) || op == O_MCOPY() || op == O_MFILL() || op == O_STOREN() || ((lp_effect(m, v) & (EF_BARRIER() + EF_WRITES())) != 0 && op != O_STORE()) {
                    safe = false
                    break
                }
                if op == O_STORE() && m.ins.b[v] < 0 && dominates(o.g, b, latch) {
                    let slot = gv_place_root(m, v)
                    if is_own_slot(m, o, slot) { ints_push(cands, v) }
                }
                v = m.ins.nx[v]
            }
            i += 1
        }
        if safe && cands.n > 0 {
            mut at = m.blk.first[exit]
            while at >= 0 && m.ins.op[at] == O_PHI() { at = m.ins.nx[at] }
            mut k = 0
            while k < cands.n {
                let s = cands.d[k]
                mut ok = true
                mut j = 0
                while j < o.g.w.t.count.d[r] && ok {
                    mut u = m.blk.first[lp_block(o.g.w.t, r, j)]
                    while u >= 0 {
                        let ou = m.ins.op[u]
                        if u != s && (ou == O_LOAD() || ou == O_STORE()) {
                            if !no_alias(m, o, s, u) { ok = false ; break }
                        }
                        u = m.ins.nx[u]
                    }
                    j += 1
                }
                if ok && at >= 0 {
                    ins_unlink(m, s)
                    ins_link_before(m, s, at)
                    any = true
                }
                k += 1
            }
        }
        r += 1
    }
    return any
}

// ---- lanes of one vector that are tested one after the other ------------------------------------------------------------------
// if p.x < 0 || p.x > 1 { .. } ; if p.y < 0 || p.y > 1 { .. }     where x and y are lanes of one vector: both comparisons are done for all lanes
// where the first test stands, and every test asks only its lane of the mask. Four comparisons and four jumps become two of each. Only for x86-64:
// there every comparison of floats has a jump of its own. The numbers compared with are constants, so nothing has to be put into lanes in the loop.

// The comparison c = lane < number (or > <= >=): rows (vector, shape, lane, condition with the lane on the left, number) in `row` from `at`
fn late_lane(m: Ir, c: int, mut row: Ints, at: int) -> bool {
    if m.ins.op[c] != O_FCMP() { return false }
    let turned = is_constant(m, m.ins.a[c])
    let x = if turned { m.ins.b[c] } else { m.ins.a[c] }
    let k = if turned { m.ins.a[c] } else { m.ins.b[c] }
    mut cond = m.ins.k[c] & 255
    if m.ins.op[x] != O_VEXT() || !is_constant(m, k) || cond < C_LT() || cond > C_GE() { return false }
    if turned { cond = if cond == C_LT() { C_GT() } else if cond == C_GT() { C_LT() } else if cond == C_LE() { C_GE() } else { C_LE() } }
    row.d[at] = m.ins.a[x]
    row.d[at + 1] = m.ins.k[x]
    row.d[at + 2] = m.ins.x[x]
    row.d[at + 3] = cond
    row.d[at + 4] = k
    return true
}

// Both comparisons of v: the row of late_lane, then condition and number of the second one
fn late_two(m: Ir, v: int, mut row: Ints, at: int) -> bool {
    if (m.ins.op[v] != O_OR() && m.ins.op[v] != O_AND()) || m.ins.ty[v] != T_I32() { return false }
    if !late_lane(m, m.ins.a[v], row, 14) || !late_lane(m, m.ins.b[v], row, 19) { return false }
    if row.d[14] != row.d[19] || row.d[15] != row.d[20] || row.d[16] != row.d[21] { return false }
    for i in irange(0, 5) { row.d[at + i] = row.d[14 + i] }
    row.d[at + 5] = row.d[22]
    row.d[at + 6] = row.d[23]
    return true
}

fn late_same_number(m: Ir, a: int, b: int) -> bool { return a == b || (m.ins.op[a] == m.ins.op[b] && m.ins.ty[a] == m.ins.ty[b] && m.ins.x[a] == m.ins.x[b]) }

// The mask of one comparison for all lanes, in front of `at`
fn late_mask(mut m: Ir, at: int, x: int, shape: int, cond: int, k: int) -> int {
    let y = put_in(m, at, O_VSPLAT(), T_V(), k, 0 - 1, 0, shape)
    let code = if cond == C_LT() || cond == C_GT() { O_VFCMGT() } else { O_VFCMGE() }
    if cond == C_LT() || cond == C_LE() { return put_in(m, at, code, T_V(), y, x, 0, shape) }
    return put_in(m, at, code, T_V(), x, y, 0, shape)
}

fn late_ask(mut m: Ir, v: int, mask: int, shape: int, lane: int) {
    let ty = if shape == 3 { T_I64() } else { T_I32() }
    let bits = put_in(m, v, O_VEXT(), ty, mask, 0 - 1, lane, shape)
    let zero = put_number(m, v, ty, 0)
    m.ins.op[v] = O_ICMP()
    m.ins.a[v] = bits
    m.ins.b[v] = zero
    m.ins.k[v] = bor(C_NE(), ty << 8)
}

fn late_lane_tests(mut m: Ir, o: Opt) -> bool {
    mut any = false
    mut found = ints_new(8)
    mut row = ints_new(32)
    ints_fill(row, 24, 0)
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        mut v = if o.g.depth.d[b] > 0 { m.blk.first[b] } else { 0 - 1 }
        while v >= 0 {
            if late_two(m, v, row, 0) { ints_push(found, v) }
            v = m.ins.nx[v]
        }
    }
    for i in irange(0, found.n) {
        let v = found.d[i]
        if v < 0 { continue }
        if !late_two(m, v, row, 0) { continue }
        mut mask = 0 - 1
        for j in irange(i + 1, found.n) {
            let u = found.d[j]
            if u < 0 { continue }
            if m.ins.op[u] != m.ins.op[v] || !late_two(m, u, row, 7) || !dominates(o.g, m.ins.blk[v], m.ins.blk[u]) { continue }
            if row.d[7] != row.d[0] || row.d[8] != row.d[1] || row.d[9] == row.d[2] || row.d[10] != row.d[3] || row.d[12] != row.d[5] { continue }
            if !late_same_number(m, row.d[11], row.d[4]) || !late_same_number(m, row.d[13], row.d[6]) { continue }
            m.pos = m.ins.pos[v]
            if mask < 0 {
                let one = late_mask(m, v, row.d[0], row.d[1], row.d[3], row.d[4])
                let two = late_mask(m, v, row.d[0], row.d[1], row.d[5], row.d[6])
                mask = put_in(m, v, if m.ins.op[v] == O_OR() { O_VOR() } else { O_VAND() }, T_V(), one, two, 0, 0)
            }
            m.pos = m.ins.pos[u]
            late_ask(m, u, mask, row.d[1], row.d[9])
            found.d[j] = 0 - 1
        }
        if mask >= 0 {
            m.pos = m.ins.pos[v]
            late_ask(m, v, mask, row.d[1], row.d[2])
            any = true
        }
    }
    return any
}

// ---- a set of characters that a branch asks for --------------------------------------------------------------------------------
// d < n && (set >> d) & 1 with d = x - lo (opt_class.r) becomes x < lo + n && (set << lo >> x) & 1 when that still has 64 bits: no subtraction.
// When only a branch asks, the bit becomes a truth value of its own. Then x86-64 takes the two apart, a comparison and `bt` with a jump each: most
// characters are too large for the set of white space, and the shift is not done for them.
fn late_set(mut m: Ir, v: int, branch: bool) -> bool {
    if m.ins.op[v] != O_AND() || m.ins.ty[v] != T_I32() { return false }
    let first = m.ins.op[m.ins.a[v]] == O_ICMP()
    let within = if first { m.ins.a[v] } else { m.ins.b[v] }
    let bit = if first { m.ins.b[v] } else { m.ins.a[v] }
    if m.ins.op[within] != O_ICMP() || m.ins.op[bit] != O_TRUNC() { return false }
    let shifted = m.ins.a[bit]
    let d = m.ins.a[within]
    if m.ins.k[within] != bor(C_ULT(), T_I64() << 8) || !is_constant(m, m.ins.b[within]) { return false }
    if m.ins.op[shifted] != O_SHR() || m.ins.ty[shifted] != T_I64() || m.ins.b[shifted] != d || !is_constant(m, m.ins.a[shifted]) { return false }
    let n = m.ins.x[m.ins.b[within]]
    if n <= 0 || n > 64 { return false }
    mut any = false
    m.pos = m.ins.pos[v]
    if is_opc(m, d, O_ADD()) {
        let lo = 0 - m.ins.x[m.ins.b[d]]
        if lo > 0 && lo < 64 && lo + n <= 64 {
            let x = m.ins.a[d]
            let set = put_number(m, v, T_I64(), (m.ins.x[m.ins.a[shifted]] & low_mask(n)) << lo)
            let end = put_number(m, v, T_I64(), lo + n)
            let below = put_in(m, v, O_ICMP(), T_I32(), x, end, 0, m.ins.k[within])
            let moved = put_in(m, v, O_TRUNC(), T_I32(), put_in(m, v, O_SHR(), T_I64(), set, x, 0, 0), 0 - 1, 0, 0)
            m.ins.a[v] = below
            m.ins.b[v] = moved
            any = true
        }
    }
    if !branch { return any }
    let left = m.ins.op[m.ins.a[v]] == O_ICMP()
    let one = put_in(m, v, O_AND(), T_I32(), if left { m.ins.b[v] } else { m.ins.a[v] }, put_number(m, v, T_I32(), 1), 0, 0)
    if left { m.ins.b[v] = one } else { m.ins.a[v] = one }
    return true
}

fn late_sets(mut m: Ir, mut o: Opt) -> bool {
    mut any = false
    count_uses(m, o)
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        let end = m.blk.last[b]
        mut c = if m.ins.op[end] == O_BR() { m.ins.a[end] } else { 0 - 1 }
        while c >= 0 && is_opc(m, max2(c, 0), O_XOR()) && one_use(o, c) { c = m.ins.a[c] }
        if c >= 0 { if one_use(o, c) { if late_set(m, c, m.ops.flags[O_NO_RECORDS()] != 0) { any = true } } }
    }
    return any
}

// ---- a byte in a range ------------------------------------------------------------------------------------------------------
// let d = c -% '0' ; if d > 9 { break } ; v = v * 10 + d     A byte wraps, so d is (c - 48) & 255. Without the mask a character below '0' is a very
// large number without a sign, which is outside as well, and inside there is nothing to cut off.

// Is v between 0 and 255 whatever happens?
fn late_small_byte(m: Ir, v: int, deep: int) -> bool {
    let op = m.ins.op[v]
    if op == O_LOAD() { return (m.ins.k[v] & 15) == M_U8() }
    if op == O_ZEXT8() { return true }
    if is_opc(m, v, O_AND()) { return right_num(m, v) >= 0 && right_num(m, v) <= 255 }
    return deep > 0 && (op == O_ZEXT() || op == O_TRUNC()) && late_small_byte(m, m.ins.a[v], deep - 1)
}

fn late_range(mut m: Ir, mut o: Opt, b: int) -> bool {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() { return false }
    let c = m.ins.a[t]
    if m.ins.op[c] != O_ICMP() || !is_constant(m, m.ins.b[c]) || !one_use(o, c) { return false }
    let d = m.ins.a[c]
    if !is_opc(m, d, O_AND()) { return false }
    let below = m.ins.a[d]
    if right_num(m, d) != 255 || !is_opc(m, below, O_ADD()) { return false }
    let first = 0 - right_num(m, below)
    if first < 1 || first > 255 || !late_small_byte(m, m.ins.a[below], 2) { return false }
    // Inside is 0 ..= most
    let k = m.ins.k[c] & 255
    let less = k == C_LT() || k == C_ULT() || k == C_GE() || k == C_UGE()
    if !less && k != C_LE() && k != C_ULE() && k != C_GT() && k != C_UGT() { return false }
    let yes = k == C_LT() || k == C_ULT() || k == C_LE() || k == C_ULE()
    let bound = right_num(m, c)
    if bound < b2i(less) || bound > 255 - first + b2i(less) || m.ins.b[t] == m.ins.c[t] { return false }
    let most = bound - b2i(less)
    let arm = if yes { m.ins.b[t] } else { m.ins.c[t] }
    // Everybody else who wants d has to stand inside
    users_want(o, m)
    let alone = n_preds(o.g, arm) == 1
    mut e = o.fl.uhead.d[d]
    while e >= 0 {
        let w = o.fl.uwho.d[e]
        e = o.fl.unext.d[e]
        if w == c { continue }
        if !alone { return false }
        if m.ins.op[w] != O_PHI() {
            if !dominates(o.g, arm, m.ins.blk[w]) { return false }
            continue
        }
        for i in irange(0, m.ins.b[w]) {
            if use_at(m, w, i) == d && !dominates(o.g, arm, m.pool.d[m.ins.a[w] + 2 * i]) { return false }
        }
    }
    e = o.fl.uhead.d[d]
    while e >= 0 {
        let w = o.fl.uwho.d[e]
        e = o.fl.unext.d[e]
        for i in irange(0, n_uses(m, w)) { if use_at(m, w, i) == d { set_use(m, w, i, below) } }
    }
    let bound_value = put_number(m, c, m.ins.ty[d], most)
    m.ins.b[c] = bound_value
    m.ins.k[c] = (if yes { C_ULE() } else { C_UGT() }) + (m.ins.k[c] & (0 - 256))
    o.fl.listed = false
    return true
}

fn late_ranges(mut m: Ir, mut o: Opt) -> bool {
    mut any = false
    count_uses(m, o)
    o.fl.listed = false
    for i in irange(0, o.g.order.n) { if late_range(m, o, o.g.order.d[i]) { any = true ; count_uses(m, o) } }
    o.fl.listed = false
    return any
}

// ---- checks behind the work ---------------------------------------------------------------------------------------------------
// x = if x % 2 == 0 { x / 2 } else { 3 * x + 1 } ; steps += 1     A check in a loop always holds, but its comparison takes the place of the operations
// the next round waits for: a round of three cycles took three or four, and which one it was depended on the address of the loop. So the checks of a
// block and what only they need go behind the arithmetic that nothing holds back. They keep their order, and nothing that touches memory, may fail
// or is a call changes its place. Only for x86-64.
fn late_plain(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_CONST() { return true }
    if op == O_PHI() || op >= O_SDIV() && op <= O_UREM() { return false }
    return m.ops.shape[op] <= 3 && (m.ops.flags[op] == 0 || m.ops.flags[op] == 1)
}

fn late_checks(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    return op == O_CHK() || op == O_CHKIDX() || op >= O_SADDT() && op <= O_UMULT()
}

fn late_asks(m: Ir, u: int, v: int) -> bool { return m.ins.a[u] == v || m.ins.b[u] == v || m.ins.c[u] == v }

// The operations from the one behind the last check that has to stay up to `end`: which of them go behind the others? `run` holds them in order, `back` is 1 for those
fn late_behind(m: Ir, o: Opt, run: Ints, mut back: Ints) -> int {
    back.n = 0
    for i in irange(0, run.n) { ints_push(back, 0) }
    mut i = run.n - 1
    while i >= 0 {
        let v = run.d[i]
        mut uses = 0
        mut stays = false
        for j in irange(i + 1, run.n) {
            let u = run.d[j]
            if late_asks(m, u, v) {
                uses += b2i(m.ins.a[u] == v) + b2i(m.ins.b[u] == v) + b2i(m.ins.c[u] == v)
                if back.d[j] == 0 { stays = true }
            }
        }
        if late_checks(m, v) {
            if stays { return i + 1 }
            back.d[i] = 1
        } else if !stays && uses > 0 && uses == o.uses.d[v] { back.d[i] = 1 }
        i -= 1
    }
    return 0
}

fn late_reorder(mut m: Ir, o: Opt, run: Ints, mut back: Ints, end: int) -> bool {
    if run.n < 3 { return false }
    let from = late_behind(m, o, run, back)
    mut last = run.n - 1
    while last >= from && (back.d[last] == 1 || m.ins.op[run.d[last]] == O_CONST()) { last -= 1 }
    mut any = false
    for i in irange(from, last) {
        if back.d[i] == 1 && late_checks(m, run.d[i]) { any = true }
    }
    if !any { return false }
    for i in irange(from, run.n) {
        if back.d[i] == 1 {
            let v = run.d[i]
            ins_unlink(m, v)
            ins_link_before(m, v, end)
        }
    }
    return true
}

fn late_order(mut m: Ir, mut o: Opt) -> bool {
    mut any = false
    mut run = ints_new(64)
    mut back = ints_new(64)
    count_uses(m, o)
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        if o.g.depth.d[b] == 0 { continue }
        run.n = 0
        mut v = m.blk.first[b]
        while v >= 0 {
            if run.n < 40 && (late_plain(m, v) || late_checks(m, v)) { ints_push(run, v) } else {
                if late_reorder(m, o, run, back, v) { any = true }
                run.n = 0
            }
            v = m.ins.nx[v]
        }
    }
    return any
}

// A chain of unsigned links: the back edge reads a 32-bit word, but the
// initial index can be the low word of a 64-bit calculation. Clear the
// upper half on entry once. ARM64 then knows the phi already holds the
// zero-extended value on both edges (sl_zero_top), including at the checks.
fn late_link(mut m: Ir, b: int, v: int) -> bool {
    let p = m.ins.a[v]
    if !lp_is_phi(m, p) || m.ins.blk[p] != b || m.ins.b[p] != 2 { return false }
    let link = lp_phi_of(m, p, b)
    if link < 0 || m.ins.op[link] != O_LOAD() || lp_mem_fmt(m, link) != M_U32() { return false }
    let i = b2i(lp_phi_from(m, p, 0) == b)
    let pre = lp_phi_from(m, p, i)
    let start = use_at(m, p, i)
    if pre == b || m.ins.op[start] != O_TRUNC() || m.ins.op[m.ins.a[start]] == O_ZEXT() { return false }
    let at = m.blk.last[pre]
    let clean = put_in(m, at, O_ZEXT(), T_I64(), start, 0 - 1, 0, 0)
    set_use(m, p, i, put_in(m, at, O_TRUNC(), T_I32(), clean, 0 - 1, 0, 0))
    return true
}

// A scanner compares a byte with two delimiters and a lower bound.
// Bytes above all three values can take the ordinary loop path at
// once. Only bypass the comparisons, keeping all loads and checks.
fn late_ordinary(mut m: Ir, o: Opt, b: int) -> bool {
    if o.g.header.d[b] != b { return false }
    let byte = case_value(m, o, b, true)
    if byte < 0 || m.ins.op[byte] != O_LOAD() || m.ins.blk[byte] != b || lp_mem_fmt(m, byte) != M_U8() || m.ins.ty[byte] != T_I64() { return false }
    let term = m.blk.last[b]
    let first = m.ins.a[term]
    if m.ins.nx[byte] != first || m.ins.nx[first] != term || !one_use(o, first) { return false }
    let mid = case_target(m, b, false)
    if n_preds(o.g, mid) != 1 || case_value(m, o, mid, false) != byte { return false }
    let second = m.ins.a[m.blk.last[mid]]
    if m.blk.first[mid] != second || m.ins.nx[second] != m.blk.last[mid] { return false }
    let low = case_target(m, mid, false)
    let check = m.blk.first[low]
    let edge = m.blk.last[low]
    if n_preds(o.g, low) != 1 || m.ins.op[edge] != O_BR() || m.ins.a[edge] != check || m.ins.nx[check] != edge { return false }
    if m.ins.op[check] != O_ICMP() || m.ins.a[check] != byte || !is_constant(m, m.ins.b[check]) || !one_use(o, check) { return false }
    let cc = m.ins.k[check] & 255
    if cc != C_GE() && cc != C_LT() { return false }
    let normal = if cc == C_GE() { m.ins.b[edge] } else { m.ins.c[edge] }
    if n_preds(o.g, normal) != 1 || has_phis(m, normal) || o.g.header.d[normal] != b { return false }
    let limit = max2(right_num(m, first), max2(right_num(m, second), right_num(m, check)))
    if limit < 0 || limit > 127 { return false }
    let cold = blk_new(m)
    blk_place_after(m, cold, b)
    fl_rename_edge(m, m.ins.b[term], b, cold)
    fl_rename_edge(m, m.ins.c[term], b, cold)
    ins_unlink(m, first)
    ins_link_last(m, first, cold)
    ins_unlink(m, term)
    ins_link_last(m, term, cold)
    m.cur = b
    m.pos = m.ins.pos[first]
    ir_br(m, ir_cmp(m, C_GT(), T_I64(), byte, ir_const(m, T_I64(), limit)), normal, cold)
    return true
}

// Character set membership used only by a branch. When the byte is
// outside the mask, skip both the variable shift and the bit test.
fn late_set_branch(mut m: Ir, o: Opt, b: int) -> bool {
    let t = m.blk.last[b]
    if m.ins.op[t] != O_BR() || m.ins.b[t] == m.ins.c[t] { return false }
    let v = m.ins.a[t]
    if m.ins.op[v] != O_AND() || m.ins.ty[v] != T_I32() || m.ins.nx[v] != t || !one_use(o, v) { return false }
    let cmp = m.ins.a[v]
    let bit = m.ins.b[v]
    if m.ins.op[cmp] != O_ICMP() || m.ins.op[bit] != O_TRUNC() || !one_use(o, bit) { return false }
    if m.ins.k[cmp] != bor(C_ULT(), T_I64() << 8) || !is_constant(m, m.ins.b[cmp]) || !late_small_byte(m, m.ins.a[cmp], 1) { return false }
    if right_num(m, cmp) < 1 || right_num(m, cmp) > 64 { return false }
    let shift = m.ins.a[bit]
    if m.ins.op[shift] != O_SHR() || !one_use(o, shift) || m.ins.ty[shift] != T_I64() { return false }
    if !is_constant(m, m.ins.a[shift]) || m.ins.b[shift] != m.ins.a[cmp] { return false }
    if m.ins.nx[cmp] != shift || m.ins.nx[shift] != bit || m.ins.nx[bit] != v { return false }
    m.pos = m.ins.pos[t]
    let part = blk_new(m)
    blk_place_after(m, part, b)
    let yes = m.ins.b[t]
    let no = m.ins.c[t]
    fl_rename_edge(m, yes, b, part)
    mut p = m.blk.first[no]
    while m.ins.op[p] == O_PHI() {
        phi_add(m, p, part, phi_on(m, p, b))
        p = m.ins.nx[p]
    }
    ins_unlink(m, shift)
    ins_link_last(m, shift, part)
    ins_remove(m, bit)
    ins_remove(m, v)
    m.ins.a[t] = cmp
    m.ins.b[t] = part
    m.cur = part
    let selected = ir_bin(m, O_AND(), T_I64(), shift, ir_const(m, T_I64(), 1))
    ir_br(m, ir_cmp(m, C_NE(), T_I64(), selected, ir_const(m, T_I64(), 0)), yes, no)
    return true
}

fn late(mut m: Ir, mut o: Opt) -> bool {
    mut any = false
    if late_sets(m, o) { any = true }
    if m.ops.flags[O_NO_RECORDS()] != 0 { if late_lane_tests(m, o) { any = true } }
    if late_ranges(m, o) { any = true }
    mut at = ints_new(8)
    gv_open_slots(m, o)
    if late_sink_slot_stores(m, o) { any = true }
    if m.ops.flags[O_NO_RECORDS()] != 0 { if skip_lanes(m, o) { any = true } }
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        if o.g.depth.d[b] > 0 {
            if late_words(m, o, b, at) { any = true }
            // x86-64 takes a byte apart no cheaper than it loads one
            if m.ops.flags[O_NO_RECORDS()] == 0 { if late_pair_loads(m, o, b) { any = true } }
        }
    }
    for i in irange(0, o.g.order.n) { if late_memory(m, o, o.g.order.d[i]) { any = true } }
    if any {
        for i in irange(0, o.g.order.n) {
            mut v = m.blk.first[o.g.order.d[i]]
            while v >= 0 {
                resolve_uses(m, v)
                v = m.ins.nx[v]
            }
        }
    }
    count_uses(m, o)
    mut time = o.time
    for i in irange(0, o.g.order.n) { if late_sums(m, o, o.g.order.d[i], time) { any = true } }
    o.time = time
    count_uses(m, o)
    if m.ops.flags[O_NO_RECORDS()] == 0 {
        for i in irange(0, o.g.order.n) {
            let b = o.g.order.d[i]
            if o.g.depth.d[b] > 0 {
                if late_ordinary(m, o, b) || late_set_branch(m, o, b) { any = true }
            }
        }
    }
    for i in irange(0, o.g.order.n) { if late_split(m, o, o.g.order.d[i]) { any = true } }
    mut copies = ints_new(8)
    for i in irange(0, o.g.order.n) {
        let b = o.g.order.d[i]
        if o.g.depth.d[b] > 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                if m.ins.op[v] == O_ZEXT() && m.ops.flags[O_NO_RECORDS()] == 0 && late_link(m, b, v) { any = true }
                if m.ins.op[v] == O_MCOPY() && !is_constant(m, m.ins.c[v]) && m.ins.ty[m.ins.c[v]] == T_I64() { ints_push(copies, v) }
                v = m.ins.nx[v]
            }
        }
    }
    for i in irange(0, copies.n) { if late_mcopy_one(m, copies.d[i]) { any = true } }
    if m.ops.flags[O_NO_RECORDS()] != 0 { if late_order(m, o) { any = true } }
    return any
}
