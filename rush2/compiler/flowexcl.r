// The solver of the memory trace: rule X. While an exclusive alias may still be used, its place is used only through it or through aliases
// made from it. Contract: docs/flow.md, section 4, step 3. This follows from the events alone and depends on no decision

// Is alias x (numbers of the instance) the alias a or made from it?
fn ax_under(t: Mt, base: int, x: int, a: int) -> bool {
    mut y = x
    while y >= 0 {
        if y == a { return true }
        y = t.al.up.d[base + y] - 1
    }
    return false
}

// Different parts of one container: split_at, chunks, pair_mut
fn ax_apart(t: Mt, base: int, x: int, a: int) -> bool {
    mut y = x
    while y >= 0 {
        if t.al.flags.d[base + y] != 0 {
            mut b = a
            while b >= 0 {
                if b != y && t.al.flags.d[base + b] == t.al.flags.d[base + y] && t.al.up.d[base + b] == t.al.up.d[base + y] { return true }
                b = t.al.up.d[base + b] - 1
            }
        }
        y = t.al.up.d[base + y] - 1
    }
    return false
}

fn ax_overlap(t: Mt, a: int, b: int) -> bool {
    if (a & 4294967295) != (b & 4294967295) { return false }
    return path_has(t, a >> 32, b >> 32) || path_has(t, b >> 32, a >> 32)
}

// Event e uses place a, reached through alias via - 1: conflicts with aliases that are alive afterwards. The set begins at word `cur`
fn ax_check(t: Mt, mut f: FlState, e: int, a: int, via: int, cur: int, n: int, made: int) {
    let base = t.iv.afirst.d[f.inst]
    let w = (n + 63) >> 6
    for i in irange(0, w) {
        mut set = f.bk.bits.d[cur + i]
        mut x = i * 64
        while set != 0 {
            if (set & 1) == 1 && x != made {
                // Another part is made from the same alias
                let part = made >= 0 && ax_apart(t, base, made, x)
                if !part && ax_overlap(t, a, t.al.a.d[base + x]) {
                    if via == 0 || (!ax_under(t, base, via - 1, x) && !ax_apart(t, base, via - 1, x)) { fl_error(f, 2, e, 0 - 1 - x) }
                }
            }
            set = (set >> 1) & 9223372036854775807
            x += 1
        }
    }
}

// The aliases that event e uses, one after the other: number i, -1 = no more. ex: 0 = the first place, 1 = the second place, 2 + i = argument
fn ax_via(t: Mt, e: int, i: int) -> int {
    let op = t.ev.op.d[e]
    if (op & 255) == ME_CALL() {
        let c = t.ev.pt.d[e]
        if i >= t.ca.n.d[c] { return 0 - 1 }
        return t.ca.ax.d[t.ca.first.d[c] + i]
    }
    if i == 0 { return (op >> 24) & 1048575 }
    if i == 1 { return (op >> 44) & 1048575 }
    return 0 - 1
}
fn ax_place(t: Mt, e: int, i: int) -> int {
    let op = t.ev.op.d[e]
    if (op & 255) == ME_CALL() { return t.ca.a.d[t.ca.first.d[t.ev.pt.d[e]] + i] }
    if (op & 255) == ME_RETURN() { return 0 - 1 }
    if i == 0 { return t.ev.a.d[e] }
    return if (op & 255) == ME_GET() { t.ev.b.d[e] } else { 0 - 1 }
}

// Backwards over an event, in the set at word `at`
fn ax_step(t: Mt, mut f: FlState, at: int, e: int) {
    if (t.ev.op.d[e] & 255) == ME_EXCL() { bits_cut(f.bk.bits, at, t.ev.pt.d[e], t.ev.pt.d[e] + 1) }
    mut i = 0
    while true {
        let via = ax_via(t, e, i)
        if via < 0 { break }
        if via > 0 { bits_set(f.bk.bits, at, via - 1, via) }
        i += 1
    }
}

fn fl_exclusive(t: Mt, mut f: FlState) {
    let n = t.iv.an.d[f.inst]
    let blocks = t.iv.bn.d[f.inst]
    let b0 = t.iv.bfirst.d[f.inst]
    fl_twice(t, f)
    if n == 0 { return }
    let w = (n + 63) >> 6
    // For each block the aliases alive at its beginning, then the set of the walk
    let from = f.bk.bits.n
    let cur = from + blocks * w
    ints_room(f.bk.bits, blocks * w + w)
    for i in irange(0, blocks * w + w) { ints_push(f.bk.bits, 0) }
    mut again = true
    while again {
        again = false
        for y in irange(0, f.bk.order.n) {
            let b = f.bk.order.d[y]
            ax_after(t, f, from, cur, w, b)
            mut k = t.bl.en.d[b0 + b]
            while k > 0 {
                k -= 1
                ax_step(t, f, cur, t.ev.sorted.d[t.bl.efirst.d[b0 + b] + k])
            }
            for i in irange(0, w) {
                if f.bk.bits.d[from + b * w + i] != f.bk.bits.d[cur + i] {
                    f.bk.bits.d[from + b * w + i] = f.bk.bits.d[cur + i]
                    again = true
                }
            }
        }
    }
    for y in irange(0, f.bk.order.n) {
        let c = f.bk.order.d[y]
        ax_after(t, f, from, cur, w, c)
        mut j = t.bl.en.d[b0 + c]
        while j > 0 {
            j -= 1
            let e = t.ev.sorted.d[t.bl.efirst.d[b0 + c] + j]
            let k = t.ev.op.d[e] & 255
            mut i2 = 0
            // A variable that ends while an alias into it is still in use: a task that is awaited later changes it
            while k != ME_DEF() {
                let via = ax_via(t, e, i2)
                if via < 0 { break }
                let a = ax_place(t, e, i2)
                if a >= 0 { ax_check(t, f, e, a, via, cur, n, if k == ME_EXCL() { t.ev.pt.d[e] } else { 0 - 1 }) }
                i2 += 1
            }
            ax_step(t, f, cur, e)
        }
    }
    f.bk.bits.n = from
}
// The set at the end of block b: what its successors have at their beginning
fn ax_after(t: Mt, mut f: FlState, from: int, cur: int, w: int, b: int) {
    let b0 = t.iv.bfirst.d[f.inst]
    for i in irange(0, w) { f.bk.bits.d[cur + i] = 0 }
    for j in irange(0, t.bl.sn.d[b0 + b]) {
        let to = from + t.bl.succ.d[t.bl.sfirst.d[b0 + b] + j] * w
        for i in irange(0, w) { f.bk.bits.d[cur + i] = bor(f.bk.bits.d[cur + i], f.bk.bits.d[to + i]) }
    }
}

// Two `mut` arguments of one call that overlap
fn fl_twice(t: Mt, mut f: FlState) {
    let base = t.iv.afirst.d[f.inst]
    mut at = 0
    while at < f.cl.n {
        let c = f.cl.d[at]
        let first = t.ca.first.d[c]
        for i in irange(first, first + t.ca.n.d[c]) {
            if t.ca.a.d[i] < 0 || (t.ca.af.d[i] & MF_MUT()) == 0 { continue }
            for j in irange(first, i) {
                if t.ca.a.d[j] < 0 || (t.ca.af.d[j] & MF_MUT()) == 0 { continue }
                if !ax_overlap(t, t.ca.a.d[i], t.ca.a.d[j]) { continue }
                if t.ca.ax.d[i] > 0 && t.ca.ax.d[j] > 0 { if ax_apart(t, base, t.ca.ax.d[i] - 1, t.ca.ax.d[j] - 1) { continue } }
                fl_error(f, 2, f.cl.d[at + 1], f.cl.d[at + 1])
            }
        }
        at += 5
    }
}
