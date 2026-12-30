// Bytes that become symbols: base64, hexadecimal numbers of two bytes and the like
//
//     for each group of 1 to 4 bytes {
//         v = the bytes, put together
//         out <- table[v >> 18 & 63], table[v >> 12 & 63], table[v >> 6 & 63], table[v & 63]
//     }
//
// A constant table of at most 64 bytes fits in four registers. x86-64 shuffles eight groups into
// 32-bit lanes and moves fields to the bytes where their symbols will stand. With interleaved
// vector loads and stores, work on sixteen groups and look up each of the four fields separately.
//
// When the loop appends to a list, every round asks whether there is room. The new loop is only taken when there is room for all rounds,
// and when the checks that stand in the loop will pass in the last of them.
// The loop itself does the rest, 1 round at least, and all of it when the lists overlap.

fn SY_LEAST() -> int { return 20 }      // rounds from which on it pays

// from: a load of the group, low and high: the lowest and highest distance of its bytes from the address; off: the distances, at: how far
// each byte is shifted in the lane, own: bytes with the same number have to keep their distance; one, one_at: the bytes of the field that is
// looked at; by, mask: of the four fields; grow: the block that makes room, or -1
struct Symbols { ok: bool, from: int, low: int, high: int, off: Ints, at: Ints, own: Ints, one: Ints, one_at: Ints, table: int, flags: int, by: Ints, mask: Ints, first: Ints, loads: int, seen: Ints, checks: Ints, put: int, grow: int, room: int, len: int, need: int }

fn sy_new() -> Symbols {
    return Symbols { ok: false, from: 0 - 1, low: 0, high: 0, off: ints_new(4), at: ints_new(4), own: ints_new(4), one: ints_new(4), one_at: ints_new(4), table: 0 - 1, flags: 0, by: ints_new(4), mask: ints_new(4), first: ints_new(4), loads: 0, seen: ints_new(4), checks: ints_new(4), put: 0 - 1, grow: 0 - 1, room: 0 - 1, len: 0 - 1, need: 0 }
}

// Behind changes of the width that lose nothing here: all that is used stands in the lower 32 bits
fn sy_plain(m: Ir, v: int) -> int {
    mut x = v
    while m.ins.op[x] == O_ZEXT() || m.ins.op[x] == O_TRUNC() { x = m.ins.a[x] }
    return x
}

// Every leaf is a byte at a distinct byte offset. The checks in
// sy_group and sy_word rule out overlaps, so no sum can carry into
// another field, and XOR combines exactly the same bits as OR.
fn sy_join(op: int) -> bool { return op == O_OR() || op == O_XOR() || op == O_ADD() }

// v << by as a sum of bytes of the group, into c.one and c.one_at
fn sy_group(m: Ir, mut c: Symbols, v: int, by: int, deep: int) -> bool {
    let x = sy_plain(m, v)
    let op = m.ins.op[x]
    if deep > 8 { return false }
    if sy_join(op) { return sy_group(m, c, m.ins.a[x], by, deep + 1) && sy_group(m, c, m.ins.b[x], by, deep + 1) }
    if op == O_SHL() { return lp_is_const(m, m.ins.b[x]) && m.ins.x[m.ins.b[x]] >= 0 && m.ins.x[m.ins.b[x]] < 32 && sy_group(m, c, m.ins.a[x], by + m.ins.x[m.ins.b[x]], deep + 1) }
    if op != O_LOAD() || (m.ins.k[x] & 15) != M_U8() || (by & 7) != 0 || by > 24 { return false }
    for i in irange(0, c.one.n) { if c.one_at.d[i] == by { return false } }
    if c.from < 0 {
        c.from = x
        c.low = m.ins.x[x]
        c.high = m.ins.x[x]
    }
    if m.ins.a[x] != m.ins.a[c.from] || m.ins.b[x] != m.ins.b[c.from] || (m.ins.k[x] & 240) != (m.ins.k[c.from] & 240) { return false }
    mut n = 0
    while n < c.off.n && c.off.d[n] != m.ins.x[x] { n += 1 }
    if n == c.off.n {
        if n == 4 { return false }
        c.low = min2(c.low, m.ins.x[x])
        c.high = max2(c.high, m.ins.x[x])
        ints_push(c.off, m.ins.x[x])
        ints_push(c.at, 0)
        ints_push(c.own, n)
        c.loads += 1
    }
    ints_push(c.one, n)
    ints_push(c.one_at, by)
    return true
}

// The bytes that field k reads have to stand in the lane as they do in its own sum. The optimiser leaves out of each sum what the field does
// not need, so no two of them have to be the same
fn sy_field(mut c: Symbols, k: int, count: int, mask: int) -> bool {
    mut top = 0
    for i in irange(0, c.one.n) { top = max2(top, c.one_at.d[i] + 8) }
    // Where a mask is missing or wider than the sum the field ends with the sum
    mut bits = 0
    while (mask >> bits) != 0 { bits += 1 }
    if mask == 0 || bits > top - count { bits = top - count }
    if bits < 1 || bits > 6 { return false }
    mut first = 0 - 1
    mut covered = 0
    for i in irange(0, c.one.n) {
        let from = max2(c.one_at.d[i], count)
        let end = min2(c.one_at.d[i] + 8, count + bits)
        if from < end {
            covered += end - from
            if first < 0 { first = i } else {
                let a = c.one.d[first]
                let b = c.one.d[i]
                let far = c.at.d[a] + c.one_at.d[i] - c.one_at.d[first] - c.at.d[b]
                if c.own.d[a] == c.own.d[b] { if far != 0 { return false } } else {
                    let old = c.own.d[b]
                    for j in irange(0, c.own.n) { if c.own.d[j] == old {
                        c.own.d[j] = c.own.d[a]
                        c.at.d[j] += far
                    } }
                }
            }
        }
    }
    if covered != bits { return false }
    // Relative to its first byte for now
    c.first.d[k] = c.one.d[first]
    c.by.d[k] = count - c.one_at.d[first]
    c.mask.d[k] = (1 << bits) - 1
    return true
}

// Finds places in the lane for all bytes: those that belong together, then the next ones
fn sy_lane(mut c: Symbols) -> bool {
    mut used = 0
    for own in irange(0, c.off.n) {
        mut low = 1 << 20
        mut high = 0 - (1 << 20)
        for i in irange(0, c.off.n) { if c.own.d[i] == own {
            low = min2(low, c.at.d[i])
            high = max2(high, c.at.d[i])
        } }
        if low <= high {
            for i in irange(0, c.off.n) { if c.own.d[i] == own { c.at.d[i] += used - low } }
            used += high - low + 8
        }
    }
    if used > 32 { return false }
    for i in irange(0, c.off.n) { for j in irange(0, i) { if c.at.d[i] == c.at.d[j] { return false } } }
    for k in irange(0, 4) { c.by.d[k] += c.at.d[c.first.d[k]] }
    return true
}

// v << by as a sum of symbols; `by` says where the symbol stands in the word
fn sy_word(m: Ir, mut c: Symbols, v: int, by: int, deep: int) -> bool {
    let x = sy_plain(m, v)
    let op = m.ins.op[x]
    if deep > 8 { return false }
    if sy_join(op) { return sy_word(m, c, m.ins.a[x], by, deep + 1) && sy_word(m, c, m.ins.b[x], by, deep + 1) }
    if op == O_SHL() { return lp_is_const(m, m.ins.b[x]) && m.ins.x[m.ins.b[x]] >= 0 && m.ins.x[m.ins.b[x]] < 32 && sy_word(m, c, m.ins.a[x], by + m.ins.x[m.ins.b[x]], deep + 1) }
    if op != O_LOAD() || (m.ins.k[x] & 255) != M_U8() || (by & 7) != 0 || by > 24 || m.ins.b[x] < 0 || m.ins.x[x] != 0 { return false }
    if c.mask.d[by / 8] != 0 || (c.table >= 0 && m.ins.a[x] != c.table) { return false }
    c.table = m.ins.a[x]
    c.flags = lp_mem_tag(m, x) << 16
    // One symbol may stand in two places
    if !lp_has(c.seen, x) {
        ints_push(c.seen, x)
        c.loads += 1
    }
    // The field: (sum >> count) & mask, one of both may be missing
    mut at = sy_plain(m, m.ins.b[x])
    mut mask = 0
    if m.ins.op[at] == O_AND() {
        if !lp_is_const(m, m.ins.b[at]) { return false }
        mask = m.ins.x[m.ins.b[at]]
        if mask < 1 || mask > 63 || (mask & (mask + 1)) != 0 { return false }
        at = sy_plain(m, m.ins.a[at])
    }
    mut count = 0
    if m.ins.op[at] == O_SHR() {
        if !lp_is_const(m, m.ins.b[at]) { return false }
        count = m.ins.x[m.ins.b[at]]
        if count < 0 || count > 31 { return false }
        at = sy_plain(m, m.ins.a[at])
    }
    c.one.n = 0
    c.one_at.n = 0
    return sy_group(m, c, at, 0, 0) && sy_field(c, by / 8, count, mask)
}

// Bytes of the constant table t, or 0
fn sy_size(m: Ir, t: int) -> int {
    if m.ins.op[t] != O_ADDR() { return 0 }
    for i in irange(0, m.dat.name.n) { if m.dat.name.d[i] == m.ins.x[t] { return if m.dat.mode.d[i] == 0 { m.dat.size.d[i] } else { 0 } } }
    return 0
}

// Does phi v of the loop keep its value unless block `grow` is entered?
fn sy_stays(m: Ir, g: Cfg, c: Symbols, r: int, v: int) -> bool {
    let latch = g.w.t.latch.d[r]
    let head = g.w.t.head.d[r]
    if c.grow < 0 { return false }
    let next = lp_phi_of(m, v, latch)
    return lp_is_phi(m, next) && m.ins.blk[next] == latch && lp_phi_of(m, next, head) == v
}

// The way out of the head for lists that are full: if room - len < need { grow }
fn sy_room(m: Ir, mut g: Cfg, mut c: Symbols, r: int) -> bool {
    let head = g.w.t.head.d[r]
    let latch = g.w.t.latch.d[r]
    let t = m.blk.last[head]
    if m.ins.op[t] != O_BR() { return false }
    let q = m.ins.a[t]
    if m.ins.op[q] != O_ICMP() || (m.ins.k[q] >> 8) != T_I64() || !lp_is_const(m, m.ins.b[q]) { return false }
    mut cc = m.ins.k[q] & 255
    if m.ins.b[t] == latch {
        cc = lp_not(cc)
        c.grow = m.ins.c[t]
    } else {
        if m.ins.c[t] != latch { return false }
        c.grow = m.ins.b[t]
    }
    if c.grow == latch || cc != C_LT() || m.ins.op[m.blk.last[c.grow]] != O_JMP() || m.ins.b[m.blk.last[c.grow]] != latch { return false }
    let d = m.ins.a[q]
    if m.ins.op[d] != O_SUB() { return false }
    c.room = m.ins.a[d]
    c.len = m.ins.b[d]
    c.need = m.ins.x[m.ins.b[q]]
    if c.need < 0 || c.need > 4096 || !lp_is_phi(m, c.room) || !lp_is_phi(m, c.len) || m.ins.blk[c.room] != head || m.ins.blk[c.len] != head { return false }
    return sy_stays(m, g, c, r, c.room)
}

// A check that a counter is below a bound. The counter only grows, so the last round answers for all
fn sy_is_check(m: Ir, mut g: Cfg, r: int, v: int) -> bool {
    let x = sy_checked(m, v)
    if x < 0 || lp_varies(g, m, r, sy_bound(m, v)) { return false }
    if m.ins.ty[x] != T_I64() { return false }
    if lp_row_step(m, g, r, lp_row(m, g, x, false, 0)) == 0 { return false }
    return g.w.v.step >= 0 && g.w.v.step <= 4096
}

// What check v wants to be below, or not above, its bound: -1 for other checks
fn sy_checked(m: Ir, v: int) -> int {
    if m.ins.op[v] == O_CHKIDX() { return m.ins.a[v] }
    let q = m.ins.a[v]
    if m.ins.op[q] != O_ICMP() || (m.ins.k[q] >> 8) != T_I64() { return 0 - 1 }
    let cc = m.ins.k[q] & 255
    return if cc == C_ULT() || cc == C_ULE() { m.ins.a[q] } else { 0 - 1 }
}
fn sy_bound(m: Ir, v: int) -> int { return if m.ins.op[v] == O_CHKIDX() { m.ins.b[v] } else { m.ins.b[m.ins.a[v]] } }

fn sy_find(m: Ir, mut g: Cfg, r: int) -> Symbols {
    mut c = sy_new()
    let head = g.w.t.head.d[r]
    let latch = g.w.t.latch.d[r]
    if g.w.t.pre.d[r] < 0 || latch < 0 || (g.w.t.count.d[r] != 1 && g.w.t.count.d[r] != 3) { return c }
    if g.w.t.count.d[r] == 1 { if latch != head { return c } } else if latch == head || !sy_room(m, g, c, r) { return c }
    mut loads = 0
    for i in irange(0, g.w.t.count.d[r]) {
        let b = lp_block(g.w.t, r, i)
        if b != c.grow {
            mut v = m.blk.first[b]
            while v >= 0 {
                let op = m.ins.op[v]
                if op == O_STORE() {
                    if c.put >= 0 { return c }
                    c.put = v
                } else if op == O_LOAD() { loads += 1 } else if op == O_CHK() || op == O_CHKIDX() {
                    if !sy_is_check(m, g, r, v) || c.checks.n >= 4 { return c }
                    ints_push(c.checks, v)
                } else if op != O_PHI() && op != O_BR() && op != O_JMP() && (op_flags(m, v) & 62) != 0 { return c }
                v = m.ins.nx[v]
            }
        }
    }
    if c.put < 0 || loads < 2 || loads > 8 { return c }
    let f = m.ins.k[c.put] & 15
    if f != M_U32() && f != M_I32() { return c }
    ints_fill(c.by, 4, 0)
    ints_fill(c.first, 4, 0)
    ints_fill(c.mask, 4, 0)
    if !sy_word(m, c, m.ins.c[c.put], 0, 0) { return c }
    for i in irange(0, 4) { if c.mask.d[i] == 0 { return c } }
    if c.loads != loads || !sy_lane(c) { return c }
    if sy_size(m, c.table) < sy_parts(c) * 16 { return c }
    // Every phi counts or stands still
    mut p = m.blk.first[head]
    while lp_is_phi(m, p) {
        if !sy_stays(m, g, c, r, p) { if lp_iv(m, g, r, p) != 1 { return c } }
        p = m.ins.nx[p]
    }
    if c.grow >= 0 {
        p = m.blk.first[latch]
        while lp_is_phi(m, p) {
            let q = lp_phi_of(m, p, head)
            if !lp_is_phi(m, q) || m.ins.blk[q] != head { return c }
            if lp_phi_of(m, q, latch) != p { return c }
            p = m.ins.nx[p]
        }
    }
    c.ok = true
    return c
}

// How many registers the table needs: 1, 2 or 4
fn sy_parts(c: Symbols) -> int {
    mut most = 0
    for i in irange(0, 4) { most = max2(most, c.mask.d[i]) }
    return if most < 16 { 1 } else if most < 32 { 2 } else { 4 }
}

// The first address of the store, -1 when it does not go on by 4 bytes in every round
fn sy_place(mut m: Ir, mut g: Cfg, c: Symbols, r: int) -> int {
    let a = m.ins.a[c.put]
    if lp_varies(g, m, r, a) && lp_is_phi(m, a) && m.ins.blk[a] != g.w.t.head.d[r] {
        // The list may move when it grows, which it does not do here. The latch only has phis like that
        let base = lp_phi_of(m, lp_phi_of(m, a, g.w.t.head.d[r]), g.w.t.pre.d[r])
        if m.ins.b[c.put] < 0 || lp_mem_scale(m, c.put) != 0 { return 0 - 1 }
        let row = lp_row(m, g, m.ins.b[c.put], false, 0)
        if lp_row_step(m, g, r, row) == 0 || g.w.v.step != 4 { return 0 - 1 }
        let first = lp_row_first_of(m, g, r, row)
        if first < 0 { return 0 - 1 }
        let index = lp_make(m, g, first)
        return lp_addi(m, g, lp_add(m, g, base, index), m.ins.x[c.put])
    }
    return sy_first(m, g, r, c.put, 4)
}

// The first address of access v, which goes on by `step` bytes, or by 1 to 4 when that is 0: then g.w.v.step says by how many
fn sy_first(mut m: Ir, mut g: Cfg, r: int, v: int, step: int) -> int {
    let row = lp_address(m, g, v)
    if row < 0 { return 0 - 1 }
    if lp_row_step(m, g, r, row) == 0 { return 0 - 1 }
    if g.w.v.step != step && (step != 0 || g.w.v.step < 1 || g.w.v.step > 4) { return 0 - 1 }
    // The search for the first value uses the same cell
    let by = g.w.v.step
    let first = lp_row_first_of(m, g, r, row)
    let made = if first < 0 { 0 - 1 } else { lp_make(m, g, first) }
    g.w.v.step = by
    return made
}

fn sy_op(mut m: Ir, op: int, shape: int, a: int, b: int, x: int) -> int { return emit(m, op, T_V(), a, b, 0 - 1, x, shape) }
fn sy_same(mut m: Ir, shape: int, x: int) -> int { return sy_op(m, O_VSPLAT(), shape, ir_const(m, if shape == 3 { T_I64() } else { T_I32() }, x), 0 - 1, 0) }

// Which byte goes where: up to four bytes for each lane, 255 = none
fn sy_shuffle(mut m: Ir, c: Symbols, step: int) -> int {
    mut half = ints_new(2)
    for h in irange(0, 2) {
        mut x = 0 - 1
        for q in irange(0, 2) {
            for i in irange(0, c.at.n) {
                let to = 32 * q + c.at.d[i]
                x = (x ^ (255 << to)) + ((step * (2 * h + q) + c.off.d[i] - c.low) << to)
            }
        }
        ints_push(half, x)
    }
    return emit(m, O_VINS(), T_V(), sy_same(m, 3, half.d[0]), ir_const(m, T_I64(), half.d[1]), 0 - 1, 1, 3)
}

struct SymbolTable { parts: Ints, below: Ints, masks: Ints }

// Subtract each table's starting byte. Out-of-range VTBL indices yield
// zero. The A64 selector also knows this as one multi-register lookup.
fn sy_lookup(mut m: Ir, t: SymbolTable, x: int) -> int {
    mut found = sy_op(m, O_VTBL(), 0, t.parts.d[0], x, 0)
    for k in irange(1, t.parts.n) {
        let index = sy_op(m, O_VSUB(), 0, x, t.below.d[k], 0)
        found = sy_op(m, O_VOR(), 0, found, sy_op(m, O_VTBL(), 0, t.parts.d[k], index, 0), 0)
    }
    return found
}

fn sy_words(mut m: Ir, c: Symbols, p: int, step: int, to: int, i: int, t: SymbolTable, order: int) {
    mut words = ints_new(4)
    for h in irange(0, 2) {
        let x = ir_load(m, T_V(), p, 0 - 1, 4 * step * h, bor(M_V() + (lp_mem_tag(m, c.from) << 16) + (m.ins.k[c.from] & MF_RO()), MF_ANY()))
        let v = sy_op(m, O_VTBL(), 0, x, order, 0)
        mut all = 0 - 1
        for k in irange(0, 4) {
            let by = c.by.d[k] - 8 * k
            let moved = if by == 0 { v } else if by > 0 { sy_op(m, O_VSHR(), 2, v, 0 - 1, by) } else { sy_op(m, O_VSHL(), 2, v, 0 - 1, 0 - by) }
            let field = sy_op(m, O_VAND(), 2, moved, t.masks.d[k], 0)
            all = if all < 0 { field } else { sy_op(m, O_VOR(), 2, all, field, 0) }
        }
        ints_push(words, sy_lookup(m, t, all))
    }
    for h in irange(0, 2) { ir_store(m, to, i, words.d[h], 16 * h, M_V() + (2 << 4) + (lp_mem_tag(m, c.put) << 16)) }
}

// The bytes of a group are in address order after LD2/3/4. Map them
// back to their positions in the word described by sy_lane. Each field
// spans at most two of those bytes, even when it crosses a boundary.
fn sy_records(mut m: Ir, c: Symbols, p: int, step: int, to: int, i: int, t: SymbolTable) {
    mut bytes = ints_new(4)
    ints_fill(bytes, 4, 0 - 1)
    let first = if step == 1 { ir_load(m, T_V(), p, 0 - 1, 0, M_V()) } else { emit(m, O_LOADN(), T_V(), p, 0 - 1, 0 - 1, step, 0) }
    for j in irange(0, c.off.n) {
        let part = c.off.d[j] - c.low
        bytes.d[c.at.d[j] / 8] = if part == 0 { first } else { emit(m, O_PROJ(), T_V(), first, 0 - 1, 0 - 1, part, 0) }
    }
    let out = ir_bin(m, O_ADD(), T_I64(), to, ir_bin(m, O_SHL(), T_I64(), i, ir_const(m, T_I64(), 2)))
    mut symbols = ints_new(4)
    for k in irange(0, 4) {
        let lane = c.by.d[k] / 8
        let bits = c.by.d[k] & 7
        mut x = bytes.d[lane]
        if bits > 0 { x = sy_op(m, O_VSHR(), 0, x, 0 - 1, bits) }
        let top = c.mask.d[k] << bits
        if top > 255 {
            let hi = sy_op(m, O_VSHL(), 0, bytes.d[lane + 1], 0 - 1, 8 - bits)
            x = sy_op(m, O_VOR(), 0, x, hi, 0)
        }
        if c.mask.d[k] != (255 >> bits) { x = sy_op(m, O_VAND(), 0, x, t.masks.d[k], 0) }
        ints_push(symbols, sy_lookup(m, t, x))
    }
    let at = m.pool.n
    ints_push(m.pool, out)
    for k in irange(0, 4) { ints_push(m.pool, symbols.d[k]) }
    emit(m, O_STOREN(), T_NONE(), at, 5, 0 - 1, 0, 0)
}

fn sy_loop(mut m: Ir, mut g: Cfg, r: int) {
    let head = g.w.t.head.d[r]
    if (m.blk.facts[head] & (LF_DONE() + LF_COUNTS())) != 0 || !lp_one_exit(g, m, r) || lp_latch_cond(m, g, r) < 0 { return }
    if g.w.t.count.d[r] > 3 { return }
    lp_facts_of(m, g, r)
    let c = sy_find(m, g, r)
    if !c.ok { return }
    let pre = g.w.t.pre.d[r]
    m.blk.facts[head] = bor(m.blk.facts[head], LF_COUNTS())
    lp_at_end(g, m, pre)
    m.pos = m.ins.pos[c.put]
    if !lp_trip(m, g, r) { return }
    let trip = g.w.v.trip
    lp_range(m, g, trip, 0)
    if g.w.v.most < SY_LEAST() || lp_hi(g, trip) < SY_LEAST() { return }
    let meets = lp_may_meet(m, g, c.put, c.from)
    let one = sy_first(m, g, r, c.from, 0)
    if one < 0 { return }
    let step = g.w.v.step
    // 16 bytes hold four groups
    let span = c.high - c.low
    let records = m.ops.flags[O_NO_RECORDS()] == 0
    if records && (c.off.n != step || span + 1 != step) { return }
    if step * 3 + span > 15 { return }
    let group = if records { 16 } else { 8 }
    let from = lp_addi(m, g, one, c.low - m.ins.x[c.from])
    let to = sy_place(m, g, c, r)
    if to < 0 { return }
    let ty = T_I64()
    mut ok = lp_cmp(m, g, C_ULT(), lp_addi(m, g, trip, 0 - SY_LEAST()), lp_int(m, g, ty, 1 << 40))
    if c.grow >= 0 {
        if lp_iv(m, g, r, c.len) != 1 || g.w.v.step < 1 || g.w.v.step > 4096 { return }
        // The last round asks for `need` bytes behind those of the others
        let grows = g.w.v.step
        let left = lp_sub(m, g, lp_phi_of(m, c.room, pre), lp_phi_of(m, c.len, pre))
        ok = lp_both(m, g, ok, lp_cmp(m, g, C_GE(), left, lp_addi(m, g, lp_muli(m, g, trip, grows), c.need - grows)))
    }
    for i in irange(0, c.checks.n) {
        let v = c.checks.d[i]
        let row = lp_row(m, g, sy_checked(m, v), false, 0)
        lp_row_step(m, g, r, row)
        let by = g.w.v.step
        let start = lp_row_first_of(m, g, r, row)
        if start < 0 { return }
        let x = lp_make(m, g, start)
        let last = lp_add(m, g, x, lp_muli(m, g, lp_addi(m, g, trip, 0 - 1), by))
        // Neither of them is so large that the counter could turn round between the two
        ok = lp_both(m, g, ok, lp_cmp(m, g, C_ULT(), x, lp_int(m, g, ty, 1 << 62)))
        ok = lp_both(m, g, ok, lp_cmp(m, g, if m.ins.op[v] == O_CHKIDX() { C_ULT() } else { m.ins.k[m.ins.a[v]] & 255 }, last, sy_bound(m, v)))
    }
    if meets {
        let behind = lp_addi(m, g, lp_add(m, g, from, lp_muli(m, g, trip, step)), span)
        let end = lp_add(m, g, to, lp_muli(m, g, trip, 4))
        ok = lp_both(m, g, ok, lp_bin(m, g, O_OR(), T_I32(), lp_cmp(m, g, C_ULE(), behind, to), lp_cmp(m, g, C_ULE(), end, from)))
    }
    if lp_const_is(m, ok, 0) { return }
    // Interleaved loads read exactly the original bytes. A shuffle may need
    // some extra input at the end. Leave at least one group to the scalar loop.
    let spare = if records { 1 } else { max2(1, (15 - span + step - 1) / step - 3) }
    let rest = lp_block_before(m, head)
    let front = lp_block_before(m, rest)
    let turn = lp_block_before(m, rest)
    let done = lp_block_before(m, rest)
    m.cur = front
    let rounds = ir_bin(m, O_AND(), ty, ir_bin(m, O_ADD(), ty, trip, ir_const(m, ty, 0 - spare)), ir_const(m, ty, 0 - group))
    let order = if records { 0 - 1 } else { sy_shuffle(m, c, step) }
    let parts = sy_parts(c)
    mut table = ints_new(4)
    mut below = ints_new(4)
    ints_fill(table, parts, 0)
    // Allocate the table in ascending registers for a direct multi-register
    // lookup. The A64 register allocator takes the high register first.
    for j in irange(0, parts) {
        let i = if records { parts - 1 - j } else { j }
        table.d[i] = ir_load(m, T_V(), c.table, 0 - 1, 16 * i, M_V() + c.flags)
        ints_push(below, if j == 0 { 0 - 1 } else { sy_same(m, 0, 16 * j) })
    }
    mut masks = ints_new(4)
    for i in irange(0, 4) {
        if records { ints_push(masks, sy_same(m, 0, c.mask.d[i])) }
        else { ints_push(masks, sy_same(m, 2, lp_wrap(T_I32(), c.mask.d[i] << (8 * i)))) }
    }
    let lookup = SymbolTable { parts: table, below: below, masks: masks }
    let zero = ir_const(m, ty, 0)
    ir_jmp(m, turn)
    // turn
    m.blk.facts[turn] = LF_DONE()
    let i = hc_phi(m, turn, ty, front, zero)
    let p = hc_phi(m, turn, ty, front, from)
    m.cur = turn
    if records { sy_records(m, c, p, step, to, i, lookup) }
    else { sy_words(m, c, p, step, to, i, lookup, order) }
    let on = ir_bin(m, O_ADD(), ty, i, ir_const(m, ty, group))
    lp_phi_add(m, i, turn, on)
    lp_phi_add(m, p, turn, ir_bin(m, O_ADD(), ty, p, ir_const(m, ty, group * step)))
    ir_br(m, ir_cmp(m, C_NE(), ty, on, rounds), turn, done)
    // Each counter goes on where the turns have ended
    m.cur = done
    mut q = m.blk.first[head]
    while lp_is_phi(m, q) {
        if !sy_stays(m, g, c, r, q) {
            let start = lp_phi_of(m, q, pre)
            lp_iv(m, g, r, q)
            m.cur = done
            let by = ir_bin(m, O_MUL(), ty, rounds, ir_const(m, ty, g.w.v.step))
            let now = ir_bin(m, O_ADD(), ty, start, by)
            let both = hc_phi(m, rest, ty, pre, start)
            lp_phi_add(m, both, done, now)
            lp_phi_set(m, q, pre, both)
        }
        q = m.ins.nx[q]
    }
    m.cur = done
    ir_jmp(m, rest)
    lp_rename_pred(m, head, pre, rest)
    m.cur = rest
    ir_jmp(m, head)
    lp_branch(m, pre, ok, front, rest)
    lp_did(g, LD_SYMBOLS())
}
