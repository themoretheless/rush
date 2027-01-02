// Two neighbouring operations on 128 bits become one on 256: x86-64 only.
//
// The optimiser knows vectors of 16 bytes and unrolls loops over them, so most operations stand there in pairs: a load from
// [p] and one from [p + 16], the same sum of both, two stores. After the selection, before registers are given, this pass
// joins such pairs. The first of a pair is the lower half of the ymm register, `lo` and `hi` below.
//
//   seeds      operations of a loop whose addresses are 16 bytes apart, and shuffles that take the same field out of
//              records of three vectors which lie behind each other; then phis of a loop that stand side by side
//              (opt_fields.r)
//   growth     from a pair to the operations that use both halves or make both operands, and to phis
//   legal      the pair stands where the later one stood: nobody may need a half before, no access to memory may pass
//              another one that could touch the same bytes
//   worth it   every pair saves one instruction; what enters or leaves in halves costs one (vinsertf128, vextractf128).
//              Pairs that hang together are kept or given up together
//
// Nearly every instruction of AVX2 does with each half of a ymm register what the xmm form does with one register, also
// those that move lanes; xy_word names the ones that qualify.
//
// A ymm register does not outlive a call (xlv_call), and the upper halves are cleared before calls and returns.

fn xpair_new() -> XPair {
    return XPair { def: ints_new(64), defb: ints_new(64), use: ints_new(64), who: ints_new(64), unx: ints_new(64), blk: ints_new(64), mate: ints_new(64), up: ints_new(64), top: ints_new(64), argp: ints_new(64), argb: ints_new(64), upper: ints_new(64), lower: ints_new(64), work: ints_new(64), group: ints_new(64), net: ints_new(64), whole: ints_new(64), twice: ints_new(64), first: ints_new(64), last: ints_new(64), next: ints_new(64) }
}

// ---- which instructions -----------------------------------------------------------------------------
// Bytes between the addresses of two halves: 16 for instructions that work on each half by itself, less for those that
// widen what they read, 0 = cannot be joined
fn xy_word(w: int) -> int {
    if (w & 0x6000) != 0x2000 { return 0 }
    let op = w & 0xFF
    let map = (w >> 8) & 3
    let pp = (w >> 10) & 3
    if map == 1 {
        if pp <= 1 {
            if op == 0x10 || op == 0x11 || op == 0x14 || op == 0x15 || op == 0x51 || op == 0xC2 || op == 0xC6 { return 16 }
            if op >= 0x54 && op <= 0x5F && op != 0x5A { return if op == 0x5B && pp == 1 { 0 } else { 16 } }
        }
        if op == 0x5B && pp == 2 { return 16 }
        if op == 0x70 && pp >= 1 { return 16 }
        if pp != 1 { return 0 }
        if op >= 0x60 && op <= 0x6D { return 16 }
        if op >= 0x71 && op <= 0x76 { return 16 }
        if op < 0xD4 || op > 0xFE { return 0 }
        // Moves, masks, and shifts whose count stands in a register
        if op == 0xD6 || op == 0xD7 || op == 0xE1 || op == 0xE2 || op == 0xE6 || op == 0xE7 || (op >= 0xF0 && op <= 0xF3) || op == 0xF7 { return 0 }
        return 16
    }
    if map == 2 && pp == 1 {
        if op <= 0x0B || (op >= 0x1C && op <= 0x1E) || (op >= 0x28 && op <= 0x29) || op == 0x2B || (op >= 0x37 && op <= 0x40) || (op >= 0x45 && op <= 0x47) { return 16 }
        if op >= 0x20 && op <= 0x25 { return xy_narrow(op - 0x20) }
        if op >= 0x30 && op <= 0x35 { return xy_narrow(op - 0x30) }
        return 0
    }
    if map == 3 && pp == 1 {
        if op == 0x08 || op == 0x09 || (op >= 0x0C && op <= 0x0F) || (op >= 0x4A && op <= 0x4C) { return 16 }
    }
    return 0
}
fn xy_narrow(k: int) -> int { return if k == 0 || k == 3 || k == 5 { 8 } else if k == 2 { 2 } else { 4 } }

// The number behind the instruction for both halves
fn xy_number(w: int, y: int) -> int {
    let k = w & 0x7FF
    if k == 0x70C { return bor(y, y << 4) }
    if k == 0x70D || k == 0x5C6 { return bor(y, y << 2) }
    return y
}

fn xy_vec(c: X64, r: int) -> bool {
    if r < VIRT() { return false }
    return c.t.kind.d[r - VIRT()] == 2
}

// The distance of xy_word for instruction i if it may be part of a pair at all
fn xy_step(c: X64, i: int) -> int {
    let f = c.p.f[i]
    let kind = xi_kind(f)
    let mem = (f & XR_MEM()) != 0
    // Of what lies in a slot only the stores: a load of 32 bytes would wait when the two halves have just been written
    if mem && (c.p.k[i] >> 4) != AS_REG() && ((c.p.k[i] >> 4) != AS_SLOT() || (f & XR_D()) != 0 || kind != XK_OP()) { return 0 }
    if (f & XR_D()) != 0 {
        if !xy_vec(c, c.p.d[i]) || c.p.d[i] == c.sel.qc { return 0 }
    }
    // The sticky register is written more than once
    if ((f & XR_N()) != 0 && c.p.n[i] == c.sel.qc) || ((f & XR_M()) != 0 && c.p.m[i] == c.sel.qc) || ((f & XR_A()) != 0 && c.p.a[i] == c.sel.qc) { return 0 }
    if (f & (XR_AW() + XR_FSET() + XR_FUSE() + XR_LOCK() + XR_TIE())) != 0 { return 0 }
    if kind == XK_COPY() { return 16 }
    if kind == XK_FMA() { return if (c.p.q[i] & 24) == 8 { 16 } else { 0 } }
    if kind != XK_OP() { return 0 }
    let step = xy_word(c.p.w[i])
    if step == 16 {
        if (f & XR_D()) == 0 && !mem { return 0 }
        return 16
    }
    // What widens takes its source from memory only: in a register the halves come from one place
    return if mem { step } else { 0 }
}

// ---- who writes and who reads ----------------------------------------------------------------------------
fn xy_use(mut c: X64, r: int, who: int) {
    if r < VIRT() { return }
    let v = r - VIRT()
    ints_push(c.sel.y.who, who)
    c.sel.y.use.d[v] = ints_push(c.sel.y.unx, c.sel.y.use.d[v]) + 1
}

fn xy_def(mut c: X64, r: int, what: int, b: int) {
    if r < VIRT() { return }
    c.sel.y.def.d[r - VIRT()] = what
    c.sel.y.defb.d[r - VIRT()] = b
}

fn xy_scan_ins(mut c: X64, i: int, b: int) {
    let f = c.p.f[i]
    let kind = xi_kind(f)
    if kind == XK_CALL() || kind == XK_FIX() || kind == XK_LOOP() {
        let row = c.p.q[i]
        let from = c.c.list.d[row]
        mut j = from
        while j < from + c.c.count.d[row] {
            xy_use(c, c.l.src.d[j], i)
            j += 1
        }
    }
    if kind == XK_DEFS() || kind == XK_RET() {
        mut j = c.p.x[i]
        while j < c.p.x[i] + c.p.y[i] {
            if kind == XK_DEFS() { xy_def(c, c.l.dst.d[j], i + 1, b) } else { xy_use(c, c.l.src.d[j], i) }
            j += 1
        }
        return
    }
    let mem = (f & XR_MEM()) != 0
    if (f & XR_N()) != 0 { xy_use(c, c.p.n[i], i) }
    if (f & XR_M()) != 0 || mem { xy_use(c, c.p.m[i], i) }
    if (f & XR_A()) != 0 { xy_use(c, c.p.a[i], i) }
    if mem { xy_use(c, c.p.i[i], i) }
    if (f & XR_D()) != 0 { xy_def(c, c.p.d[i], i + 1, b) }
    if (f & XR_AW()) != 0 { xy_def(c, c.p.a[i], i + 1, b) }
}

fn xy_scan(mut c: X64) {
    let nv = c.t.kind.n
    ints_fill(c.sel.y.def, nv, 0)
    ints_fill(c.sel.y.defb, nv, 0)
    ints_fill(c.sel.y.use, nv, 0)
    ints_fill(c.sel.y.upper, nv, 0)
    ints_fill(c.sel.y.lower, nv, 0)
    ints_fill(c.sel.y.whole, nv, 0)
    ints_fill(c.sel.y.twice, nv, 0)
    ints_fill(c.sel.y.blk, c.p.cnt, 0)
    ints_fill(c.sel.y.mate, c.p.cnt + c.h.v.n, 0)
    ints_fill(c.sel.y.up, c.p.cnt + c.h.v.n, 0)
    ints_fill(c.sel.y.top, c.h.v.n, 0)
    ints_fill(c.sel.y.argp, c.h.arg.n, 0)
    ints_fill(c.sel.y.argb, c.h.arg.n, 0)
    c.sel.y.who.n = 0
    c.sel.y.unx.n = 0
    c.sel.y.work.n = 0
    mut b = 0
    while b < c.b.n {
        let from = c.sp.at.d[c.b.sp.d[b]]
        let end = xy_end(c, b)
        mut i = from
        while i < end {
            c.sel.y.blk.d[i] = b
            xy_scan_ins(c, i, b)
            i += 1
        }
        mut p = c.b.phat.d[b]
        while p < c.b.phat.d[b] + c.b.phn.d[b] {
            c.sel.y.top.d[p] = b
            xy_def(c, c.h.reg.d[p], 0 - 1 - p, b)
            mut j = 0
            while j < c.b.pn.d[b] {
                let row = c.h.at.d[p] + j
                c.sel.y.argp.d[row] = p
                c.sel.y.argb.d[row] = c.b.pred.d[c.b.pat.d[b] + j]
                xy_use(c, c.h.arg.d[row], 0 - 1 - row)
                j += 1
            }
            p += 1
        }
        b += 1
    }
}

// The instruction behind the last one of block b
fn xy_end(c: X64, b: int) -> int {
    let s = c.b.sp.d[b] + c.b.spn.d[b] - 1
    return c.sp.at.d[s] + c.sp.n.d[s]
}
// What has to happen before block b is left stands in front of this one
fn xy_leave(c: X64, b: int) -> int {
    if c.chain.d[b] != 0 { return c.sp.at.d[c.b.sp.d[b] + c.b.spn.d[b] - 1] }
    return xy_end(c, b) - 1
}

// ---- pairs ---------------------------------------------------------------------------------------------------
fn xy_mark(mut c: X64, lo: int, hi: int, rl: int, rh: int) {
    c.sel.y.mate.d[lo] = hi + 1
    c.sel.y.mate.d[hi] = lo + 1
    c.sel.y.up.d[lo] = 0
    c.sel.y.up.d[hi] = 1
    if rl >= VIRT() {
        c.sel.y.upper.d[rl - VIRT()] = rh - VIRT() + 1
        c.sel.y.lower.d[rh - VIRT()] = rl - VIRT() + 1
    }
    ints_push(c.sel.y.work, lo)
}

fn xy_part(mut c: X64, lo: int) {
    let hi = c.sel.y.mate.d[lo] - 1
    c.sel.y.mate.d[lo] = 0
    c.sel.y.mate.d[hi] = 0
    c.sel.y.up.d[hi] = 0
    let rl = xy_result(c, lo)
    if rl >= VIRT() {
        c.sel.y.upper.d[rl - VIRT()] = 0
        c.sel.y.lower.d[xy_result(c, hi) - VIRT()] = 0
    }
}

// The register that instruction or phi e writes, or -1
fn xy_result(c: X64, e: int) -> int {
    if e >= c.p.cnt { return c.h.reg.d[e - c.p.cnt] }
    return if (c.p.f[e] & XR_D()) != 0 { c.p.d[e] } else { NONE() }
}

// Are the registers x and y the two halves of a pair?
fn xy_are(c: X64, x: int, y: int) -> bool {
    if x < VIRT() || y < VIRT() { return false }
    return c.sel.y.upper.d[x - VIRT()] == y - VIRT() + 1
}

// Plain loads or stores of the same field of two records (xy_record_seeds), or loads that overlap: not one access, but one for each half of a register
fn xy_is_split(c: X64, lo: int, hi: int) -> bool {
    return (c.p.f[lo] & XR_MEM()) != 0 && (c.p.w[lo] == XW_MOVUPS() || c.p.w[lo] == XW_MOVUPSS()) && (c.p.x[hi] - c.p.x[lo] == 48 || ((c.p.f[lo] & XR_D()) != 0 && c.p.x[hi] - c.p.x[lo] > 0 && c.p.x[hi] - c.p.x[lo] < 16))
}

fn xy_try(mut c: X64, lo: int, hi: int) -> bool {
    if lo == hi { return false }
    if c.sel.y.mate.d[lo] != 0 || c.sel.y.mate.d[hi] != 0 || c.sel.y.blk.d[lo] != c.sel.y.blk.d[hi] { return false }
    if c.p.w[lo] != c.p.w[hi] || c.p.f[lo] != c.p.f[hi] || c.p.y[lo] != c.p.y[hi] || c.p.q[lo] != c.p.q[hi] { return false }
    let b = c.sel.y.blk.d[lo]
    if b >= c.b.nrir { return false }
    if c.b.head.d[b] < 0 { return false }
    let step = xy_step(c, lo)
    if step == 0 || xy_step(c, hi) == 0 { return false }
    let f = c.p.f[lo]
    if (f & XR_MEM()) != 0 {
        if c.p.m[lo] != c.p.m[hi] || c.p.i[lo] != c.p.i[hi] || c.p.k[lo] != c.p.k[hi] || c.p.r[lo] != c.p.r[hi] { return false }
        if c.p.x[hi] - c.p.x[lo] != step && !(xy_is_split(c, lo, hi) && xy_moves(c, lo)) { return false }
    } else if (f & XR_M()) != 0 && (f & XR_N()) != 0 && ((c.p.w[lo] & 0x800000) != 0 || (xi_kind(f) == XK_FMA() && (c.p.q[lo] & 32) == 0)) {
        if !xy_are(c, c.p.n[lo], c.p.n[hi]) && (xy_are(c, c.p.n[lo], c.p.m[hi]) || xy_are(c, c.p.m[lo], c.p.n[hi])) {
            let t = c.p.n[hi]
            c.p.n[hi] = c.p.m[hi]
            c.p.m[hi] = t
        }
    }
    let d = (f & XR_D()) != 0
    xy_mark(c, lo, hi, if d { c.p.d[lo] } else { NONE() }, if d { c.p.d[hi] } else { NONE() })
    return true
}

fn xy_try_phis(mut c: X64, p: int, q: int) {
    let lo = c.p.cnt + p
    let hi = c.p.cnt + q
    if p == q || c.sel.y.top.d[p] != c.sel.y.top.d[q] || c.sel.y.mate.d[lo] != 0 || c.sel.y.mate.d[hi] != 0 { return }
    if c.sel.y.top.d[p] >= c.b.nrir { return }
    if c.b.head.d[c.sel.y.top.d[p]] != c.sel.y.top.d[p] { return }
    if !xy_vec(c, c.h.reg.d[p]) || !xy_vec(c, c.h.reg.d[q]) { return }
    xy_mark(c, lo, hi, c.h.reg.d[p], c.h.reg.d[q])
}

// The operands x and y of a pair: made by operations that are a pair, too?
fn xy_back(mut c: X64, x: int, y: int) {
    if x < VIRT() || y < VIRT() || x == y { return }
    let dx = c.sel.y.def.d[x - VIRT()]
    let dy = c.sel.y.def.d[y - VIRT()]
    if dx > 0 && dy > 0 { xy_try(c, dx - 1, dy - 1) }
    if dx < 0 && dy < 0 { xy_try_phis(c, 0 - 1 - dx, 0 - 1 - dy) }
}

// ---- loads that two operations share ------------------------------------------------------------------------
// a[i - 1] + a[i + 1]: what is the right neighbour for one half is the left one for the other. The word is loaded
// once and two operations use it, in one half as a register, where the other half reads memory. If both users
// have such a partner they read memory, too
fn xy_unfold(mut c: X64, m: Ir, b: int) -> bool {
    let from = c.sp.at.d[c.b.sp.d[b]]
    let end = xy_end(c, b)
    if end - from > 600 { return false }
    mut some = false
    mut i = from
    while i < end {
        if c.p.w[i] == XW_MOVUPS() && xy_step(c, i) == 16 && (c.p.f[i] & XR_MEM()) != 0 {
            if xy_unfold_load(c, m, i, from, end) { some = true }
        }
        i += 1
    }
    return some
}

fn xy_unfold_load(mut c: X64, m: Ir, i: int, from: int, end: int) -> bool {
    let u = c.sel.y.use.d[c.p.d[i] - VIRT()]
    if u == 0 { return false }
    let w = c.sel.y.unx.d[u - 1]
    if w == 0 { return false }
    if c.sel.y.unx.d[w - 1] != 0 { return false }
    let x = c.sel.y.who.d[u - 1]
    let y = c.sel.y.who.d[w - 1]
    if x == y || !xy_moves(c, i) { return false }
    let px = xy_partner(c, m, i, x, from, end)
    let py = xy_partner(c, m, i, y, from, end)
    if px < 0 || py < 0 { return false }
    xy_to_memory(c, i, x, px)
    xy_to_memory(c, i, y, py)
    c.p.f[i] = xk_of(XK_DEAD())
    c.p.w[i] = 0
    return true
}

// The operation like x that reads the 16 bytes beside those of load i, or -1 if x cannot read memory itself
fn xy_partner(c: X64, m: Ir, i: int, x: int, from: int, end: int) -> int {
    if x <= i || x >= end { return 0 - 1 }
    let f = c.p.f[x]
    let d = c.p.d[i]
    if xi_kind(f) != XK_OP() || (f & (XR_N() + XR_M() + XR_MEM() + XR_A() + XR_IMM())) != XR_N() + XR_M() || xy_step(c, x) != 16 { return 0 - 1 }
    if c.p.m[x] != d && (c.p.n[x] != d || (c.p.w[x] & 0x800000) == 0) { return 0 - 1 }
    mut j = i + 1
    while j < x {
        let t = xy_touches(c, j)
        if t == 3 || (t == 2 && !xy_apart(c, m, i, j)) { return 0 - 1 }
        j += 1
    }
    j = from
    while j < end {
        let g = c.p.f[j]
        if c.p.w[j] == c.p.w[x] && xi_kind(g) == XK_OP() && (g & XR_MEM()) != 0 && c.p.m[j] == c.p.m[i] && c.p.i[j] == c.p.i[i] && c.p.k[j] == c.p.k[i] {
            if c.p.x[j] == c.p.x[i] - 16 || c.p.x[j] == c.p.x[i] + 16 { return j }
        }
        j += 1
    }
    return 0 - 1
}

fn xy_to_memory(mut c: X64, i: int, x: int, partner: int) {
    if c.p.m[x] != c.p.d[i] { c.p.n[x] = c.p.m[x] }
    c.p.m[x] = c.p.m[i]
    c.p.i[x] = c.p.i[i]
    c.p.k[x] = c.p.k[i]
    c.p.x[x] = c.p.x[i]
    c.p.r[x] = c.p.r[i]
    c.p.f[x] = c.p.f[partner]
    // It counts as an access to the memory of the load from now on
    c.p.v[x] = c.p.v[i]
}

fn xy_reads(c: X64, i: int, r: int) -> int {
    let f = c.p.f[i]
    mut got = 0
    if (f & XR_N()) != 0 && c.p.n[i] == r { got += 1 }
    if (f & (XR_M() + XR_MEM())) == XR_M() && c.p.m[i] == r { got += 2 }
    if (f & XR_A()) != 0 && c.p.a[i] == r { got += 4 }
    return got
}

fn xy_forth(mut c: X64, x: int, y: int) {
    mut u = c.sel.y.use.d[x - VIRT()]
    while u != 0 {
        let i = c.sel.y.who.d[u - 1]
        u = c.sel.y.unx.d[u - 1]
        mut w = c.sel.y.use.d[y - VIRT()]
        mut left = 16
        while w != 0 && left > 0 {
            let j = c.sel.y.who.d[w - 1]
            w = c.sel.y.unx.d[w - 1]
            left -= 1
            if i >= 0 && j >= 0 {
                let how = xy_reads(c, i, x)
                let other = xy_reads(c, j, y)
                let turn = (c.p.w[i] & 0x800000) != 0 && bor(how, other) <= 3
                if how != 0 && other != 0 && (how == other || turn) {
                    if xy_try(c, i, j) { w = 0 }
                }
            }
            if i < 0 && j < 0 {
                let p = c.sel.y.argp.d[0 - 1 - i]
                let q = c.sel.y.argp.d[0 - 1 - j]
                if c.sel.y.argb.d[0 - 1 - i] == c.sel.y.argb.d[0 - 1 - j] { xy_try_phis(c, p, q) }
            }
        }
    }
}

fn xy_grow(mut c: X64) {
    while c.sel.y.work.n > 0 {
        let lo = ints_pop(c.sel.y.work)
        let hi = c.sel.y.mate.d[lo] - 1
        if lo >= c.p.cnt {
            let p = lo - c.p.cnt
            let q = hi - c.p.cnt
            mut j = 0
            while j < c.b.pn.d[c.sel.y.top.d[p]] {
                xy_back(c, c.h.arg.d[c.h.at.d[p] + j], c.h.arg.d[c.h.at.d[q] + j])
                j += 1
            }
        } else {
            let f = c.p.f[lo]
            if (f & XR_N()) != 0 { xy_back(c, c.p.n[lo], c.p.n[hi]) }
            if (f & (XR_M() + XR_MEM())) == XR_M() { xy_back(c, c.p.m[lo], c.p.m[hi]) }
            if (f & XR_A()) != 0 { xy_back(c, c.p.a[lo], c.p.a[hi]) }
        }
        let r = xy_result(c, lo)
        if r >= VIRT() { xy_forth(c, r, xy_result(c, hi)) }
    }
}

// The operation in from..end whose address is `by` bytes behind the one of i, and equal otherwise
fn xy_beside(c: X64, i: int, by: int, from: int, end: int) -> int {
    mut j = from
    while j < end {
        if c.sel.y.mate.d[j] == 0 && c.p.w[j] == c.p.w[i] && c.p.f[j] == c.p.f[i] && c.p.m[j] == c.p.m[i] && c.p.i[j] == c.p.i[i] && c.p.k[j] == c.p.k[i] && c.p.r[j] == c.p.r[i] && c.p.x[j] == c.p.x[i] + by { return j }
        j += 1
    }
    return 0 - 1
}

// Does the address of i change from round to round? What stands still may have been written in smaller parts just before,
// and a processor waits when it reads those as one
fn xy_moves(c: X64, i: int) -> bool { return xy_varies(c, c.p.m[i], c.sel.y.blk.d[i]) || xy_varies(c, c.p.i[i], c.sel.y.blk.d[i]) }
fn xy_varies(c: X64, r: int, b: int) -> bool {
    if r < VIRT() { return false }
    return mb_in_loop(c.b, c.sel.y.defb.d[r - VIRT()], c.b.head.d[b])
}

// Is register y loaded from `by` bytes behind the place that x comes from?
fn xy_loads_apart(c: X64, x: int, y: int, by: int) -> bool {
    if x < VIRT() || y < VIRT() { return false }
    let i = c.sel.y.def.d[x - VIRT()] - 1
    let j = c.sel.y.def.d[y - VIRT()] - 1
    if i < 0 || j < 0 { return false }
    if c.p.w[i] != XW_MOVUPS() || c.p.w[j] != c.p.w[i] || (c.p.f[i] & XR_MEM()) == 0 || c.p.f[j] != c.p.f[i] { return false }
    return c.p.m[j] == c.p.m[i] && c.p.i[j] == c.p.i[i] && c.p.k[j] == c.p.k[i] && c.p.x[j] == c.p.x[i] + by && xy_moves(c, i)
}

// Records of three lanes (xv_threes): the vectors that belong together are 48 bytes apart. They are loaded one by one and
// put together, everything behind them is done for both
fn xy_record_seeds(mut c: X64, from: int, end: int) {
    mut i = from
    while i < end {
        let w = c.p.w[i]
        if (w == XW_BLENDPS() || w == XW_BLENDPD() || w == XW_SHUFPD()) && (c.p.f[i] & XR_MEM()) == 0 && c.sel.y.mate.d[i] == 0 {
            mut j = from
            while j < end {
                if j != i && c.p.w[j] == w && c.p.f[j] == c.p.f[i] && c.p.y[j] == c.p.y[i] && c.sel.y.mate.d[j] == 0 {
                    if xy_loads_apart(c, c.p.n[i], c.p.n[j], 48) && xy_loads_apart(c, c.p.m[i], c.p.m[j], 48) {
                        if xy_try(c, i, j) { xy_grow(c) }
                        j = end
                    }
                }
                j += 1
            }
        }
        i += 1
    }
}

fn xy_seeds(mut c: X64, b: int) {
    let from = c.sp.at.d[c.b.sp.d[b]]
    let end = xy_end(c, b)
    if end - from > 600 { return }
    xy_record_seeds(c, from, end)
    mut i = from
    while i < end {
        if (c.p.f[i] & XR_MEM()) != 0 && c.sel.y.mate.d[i] == 0 {
            let step = xy_step(c, i)
            if step != 0 {
                // A store may stand still: whoever reads a part of it gets it from there
                if xy_moves(c, i) || xy_touches(c, i) == 2 {
                    // Pairs are counted from the lowest address
                    mut lo = i
                    mut left = 32
                    while left > 0 {
                        let j = xy_beside(c, lo, 0 - step, from, end)
                        if j < 0 { left = 0 } else { lo = j }
                        left -= 1
                    }
                    let hi = xy_beside(c, lo, step, from, end)
                    if hi >= 0 {
                        if xy_try(c, lo, hi) { xy_grow(c) }
                    }
                }
            }
        }
        i += 1
    }
}

// Phis of the loop at b that nothing has joined so far
fn xy_phi_seeds(mut c: X64, b: int) {
    if c.b.head.d[b] != b { return }
    let from = c.b.phat.d[b]
    for p in irange(from, from + c.b.phn.d[b] - 1) {
        if c.sel.y.mate.d[c.p.cnt + p] == 0 && c.sel.y.mate.d[c.p.cnt + p + 1] == 0 {
            xy_try_phis(c, p, p + 1)
            xy_grow(c)
        }
    }
}

// ---- legal ------------------------------------------------------------------------------------------------------
// Where instruction i stands afterwards
fn xy_place(c: X64, i: int) -> int { return if c.sel.y.mate.d[i] == 0 { i } else { max2(i, c.sel.y.mate.d[i] - 1) } }

// Is anyone in need of register r before instruction `at` of block b?
fn xy_early(c: X64, r: int, at: int, b: int) -> bool {
    mut u = c.sel.y.use.d[r - VIRT()]
    while u != 0 {
        let i = c.sel.y.who.d[u - 1]
        u = c.sel.y.unx.d[u - 1]
        if i >= 0 {
            if c.sel.y.blk.d[i] == b && xy_place(c, i) <= at { return true }
        } else if c.sel.y.argb.d[0 - 1 - i] == b && xy_leave(c, b) <= at { return true }
    }
    return false
}

// 0 = leaves memory alone, 1 = reads, 2 = writes, 3 = anything may happen
fn xy_touches(c: X64, i: int) -> int {
    let f = c.p.f[i]
    let kind = xi_kind(f)
    if kind == XK_CALL() || kind == XK_LOOP() || (f & XR_LOCK()) != 0 { return 3 }
    if (f & XR_MEM()) == 0 || kind == XK_LEA() { return 0 }
    if (f & XR_D()) != 0 || ((f & XR_FSET()) != 0 && xw_compares(c.p.w[i])) { return 1 }
    return 2
}
// Does it leave the function or the block, so that everybody sees what has been written?
fn xy_leaves(c: X64, i: int) -> bool {
    let kind = xi_kind(c.p.f[i])
    return kind == XK_CHK() || kind == XK_BRX() || kind == XK_FIX() || kind == XK_COLD() || kind == XK_TRAP()
}

fn xy_apart(c: X64, m: Ir, i: int, j: int) -> bool {
    if c.p.m[i] == c.p.m[j] && c.p.i[i] == c.p.i[j] && c.p.k[i] == c.p.k[j] && c.p.r[i] == c.p.r[j] {
        // No access here is longer than 16 bytes
        if c.p.x[i] + 16 <= c.p.x[j] || c.p.x[j] + 16 <= c.p.x[i] { return true }
    }
    let u = c.p.v[i]
    let w = c.p.v[j]
    let ou = m.ins.op[u]
    let ow = m.ins.op[w]
    if (ou != O_LOAD() && ou != O_STORE()) || (ow != O_LOAD() && ow != O_STORE()) { return false }
    return xl_apart(m, u, w)
}

// Two accesses i < j whose order changes
fn xy_crossing(c: X64, m: Ir, i: int, j: int) -> bool {
    if c.sel.y.mate.d[i] == j + 1 { return false }
    if xy_place(c, i) < xy_place(c, j) { return false }
    let a = xy_touches(c, i)
    let b = xy_touches(c, j)
    if a == 2 && xy_leaves(c, j) { return true }
    if a == 0 || b == 0 || (a == 1 && b == 1) { return false }
    if a == 3 || b == 3 { return true }
    return !xy_apart(c, m, i, j)
}

fn xy_order_ok(c: X64, m: Ir, lo: int) -> bool {
    let hi = c.sel.y.mate.d[lo] - 1
    let from = min2(lo, hi)
    let at = max2(lo, hi)
    if (c.p.f[lo] & XR_MEM()) == 0 { return true }
    mut j = from + 1
    while j < at {
        if xy_crossing(c, m, from, j) { return false }
        j += 1
    }
    return true
}

// ---- worth it ----------------------------------------------------------------------------------------------------------
fn xy_freq(c: X64, i: int) -> int { return c.b.freq.d[c.sel.y.blk.d[i]] }

// What it costs to have register r as 16 bytes: the upper half of a pair is taken out
fn xy_out_cost(c: X64, r: int, freq: int) -> int {
    if r < VIRT() { return 0 }
    return if c.sel.y.lower.d[r - VIRT()] != 0 { freq } else { 0 }
}

// Is x a number in both lanes which only pairs read, in both halves? Then it is made for four lanes at once
fn xy_all_lanes(c: X64, x: int) -> bool {
    let i = c.sel.y.def.d[x - VIRT()] - 1
    if i < 0 { return false }
    if xi_kind(c.p.f[i]) != XK_OP() || c.p.w[i] != XW_MOVDDUP() || c.sel.y.mate.d[i] != 0 { return false }
    mut u = c.sel.y.use.d[x - VIRT()]
    while u != 0 {
        let j = c.sel.y.who.d[u - 1]
        u = c.sel.y.unx.d[u - 1]
        if j < 0 { return false }
        if c.sel.y.mate.d[j] == 0 { return false }
        if xy_reads(c, j, x) != xy_reads(c, c.sel.y.mate.d[j] - 1, x) { return false }
    }
    return true
}

fn xy_paired(c: X64, r: int) -> bool { return c.sel.y.upper.d[r - VIRT()] != 0 || c.sel.y.lower.d[r - VIRT()] != 0 }

// The operands x and y of a pair
fn xy_in_cost(c: X64, x: int, y: int, freq: int) -> int {
    if xy_are(c, x, y) { return 0 }
    if x < VIRT() || y < VIRT() { return 4 * freq }
    if x == y {
        if xy_all_lanes(c, x) { return 0 }
        if !xy_paired(c, x) { return min2(freq, c.b.freq.d[c.sel.y.defb.d[x - VIRT()]]) }
    }
    if xy_across(c, x, y) { return freq }
    return freq + xy_out_cost(c, x, freq) + xy_out_cost(c, y, freq)
}

// The upper half of one register and the lower half of another: vperm2f128 takes both at once
fn xy_across(c: X64, x: int, y: int) -> bool {
    if x < VIRT() || y < VIRT() { return false }
    return c.sel.y.lower.d[x - VIRT()] != 0 && c.sel.y.upper.d[y - VIRT()] != 0
}

fn xy_zero(c: X64, code: int) -> bool {
    if code >= NONE() { return false }
    let row = 0 - 2 - code
    if c.k.kind.d[row] == KC_UNDEF() { return true }
    return c.k.kind.d[row] == KC_FLT() && c.k.aux.d[row] == 2 && c.k.val.d[row] == 0
}

// What the pair of phis costs on the ways into its block, -1 = it cannot be done
fn xy_phi_cost(c: X64, p: int, q: int) -> int {
    let b = c.sel.y.top.d[p]
    mut cost = 0
    mut j = 0
    while j < c.b.pn.d[b] {
        let x = c.h.arg.d[c.h.at.d[p] + j]
        let y = c.h.arg.d[c.h.at.d[q] + j]
        let from = c.b.pred.d[c.b.pat.d[b] + j]
        if !(xy_zero(c, x) && xy_zero(c, y)) {
            if x < VIRT() || y < VIRT() { return 0 - 1 }
            if !xy_are(c, x, y) {
                if !xy_there(c, x, from) || !xy_there(c, y, from) { return 0 - 1 }
                cost += c.b.freq.d[from] + xy_out_cost(c, x, c.b.freq.d[from]) + xy_out_cost(c, y, c.b.freq.d[from])
            }
        }
        j += 1
    }
    return cost
}

// Is register r there where block b is about to be left?
fn xy_there(c: X64, r: int, b: int) -> bool {
    let d = c.sel.y.def.d[r - VIRT()]
    if d <= 0 || c.sel.y.defb.d[r - VIRT()] != b { return true }
    return xy_place(c, d - 1) < xy_leave(c, b)
}

// Users of the upper half r that are no part of a pair take it out themselves. -1 = one of them cannot
fn xy_users_cost(c: X64, r: int) -> int {
    mut cost = 0
    mut u = c.sel.y.use.d[r - VIRT()]
    while u != 0 {
        let i = c.sel.y.who.d[u - 1]
        u = c.sel.y.unx.d[u - 1]
        if i >= 0 {
            if c.sel.y.mate.d[i] == 0 { cost += xy_freq(c, i) }
        } else {
            let row = 0 - 1 - i
            if c.sel.y.mate.d[c.p.cnt + c.sel.y.argp.d[row]] == 0 {
                if !xy_there(c, r, c.sel.y.argb.d[row]) { return 0 - 1 }
                cost += c.b.freq.d[c.sel.y.argb.d[row]]
            }
        }
    }
    return cost
}

fn xy_cost(c: X64, lo: int) -> int {
    let hi = c.sel.y.mate.d[lo] - 1
    mut cost = 0
    if lo >= c.p.cnt { cost = xy_phi_cost(c, lo - c.p.cnt, hi - c.p.cnt) } else {
        let f = c.p.f[lo]
        let freq = xy_freq(c, lo)
        if (f & XR_N()) != 0 { cost += xy_in_cost(c, c.p.n[lo], c.p.n[hi], freq) }
        if (f & (XR_M() + XR_MEM())) == XR_M() { cost += xy_in_cost(c, c.p.m[lo], c.p.m[hi], freq) }
        if (f & XR_A()) != 0 { cost += xy_in_cost(c, c.p.a[lo], c.p.a[hi], freq) }
        // It takes as many instructions as before
        if xy_is_split(c, lo, hi) { cost += freq }
    }
    let r = xy_result(c, hi)
    if cost < 0 || r < VIRT() { return cost }
    let out = xy_users_cost(c, r)
    return if out < 0 { out } else { cost + out }
}

fn xy_find(mut c: X64, e: int) -> int {
    mut u = e
    while c.sel.y.group.d[u] != u {
        c.sel.y.group.d[u] = c.sel.y.group.d[c.sel.y.group.d[u]]
        u = c.sel.y.group.d[u]
    }
    return u
}

// Pair lo reads x and y; if they are a pair, both belong together
fn xy_tie(mut c: X64, lo: int, x: int, y: int) {
    if !xy_are(c, x, y) { return }
    let d = c.sel.y.def.d[x - VIRT()]
    let a = xy_find(c, if d > 0 { d - 1 } else { c.p.cnt - 1 - d })
    let b = xy_find(c, lo)
    c.sel.y.group.d[max2(a, b)] = min2(a, b)
}

fn xy_groups(mut c: X64) {
    let n = c.sel.y.mate.n
    ints_fill(c.sel.y.net, n, 0)
    ints_fill(c.sel.y.group, n, 0)
    mut e = 0
    while e < n {
        c.sel.y.group.d[e] = e
        e += 1
    }
    e = 0
    while e < n {
        if c.sel.y.mate.d[e] != 0 && c.sel.y.up.d[e] == 0 {
            let hi = c.sel.y.mate.d[e] - 1
            if e >= c.p.cnt {
                mut j = 0
                while j < c.b.pn.d[c.sel.y.top.d[e - c.p.cnt]] {
                    xy_tie(c, e, c.h.arg.d[c.h.at.d[e - c.p.cnt] + j], c.h.arg.d[c.h.at.d[hi - c.p.cnt] + j])
                    j += 1
                }
            } else {
                let f = c.p.f[e]
                if (f & XR_N()) != 0 { xy_tie(c, e, c.p.n[e], c.p.n[hi]) }
                if (f & (XR_M() + XR_MEM())) == XR_M() { xy_tie(c, e, c.p.m[e], c.p.m[hi]) }
                if (f & XR_A()) != 0 { xy_tie(c, e, c.p.a[e], c.p.a[hi]) }
            }
        }
        e += 1
    }
}

// Takes apart what cannot be or is not worth it, until nothing changes. Returns the number of pairs left
fn xy_settle(mut c: X64, m: Ir) -> int {
    let n = c.sel.y.mate.n
    mut again = true
    while again {
        again = false
        mut e = 0
        while e < n {
            if c.sel.y.mate.d[e] != 0 && c.sel.y.up.d[e] == 0 {
                mut ok = xy_cost(c, e) >= 0
                if ok && e < c.p.cnt {
                    let at = xy_place(c, e)
                    let r = xy_result(c, e)
                    if r >= VIRT() { ok = !xy_early(c, r, at, c.sel.y.blk.d[e]) && !xy_early(c, xy_result(c, c.sel.y.mate.d[e] - 1), at, c.sel.y.blk.d[e]) }
                    if ok { ok = xy_order_ok(c, m, e) }
                }
                if !ok {
                    xy_part(c, e)
                    again = true
                }
            }
            e += 1
        }
        if !again {
            xy_groups(c)
            e = 0
            while e < n {
                if c.sel.y.mate.d[e] != 0 && c.sel.y.up.d[e] == 0 {
                    let g = xy_find(c, e)
                    c.sel.y.net.d[g] += (if e < c.p.cnt { xy_freq(c, e) } else { 0 }) - xy_cost(c, e)
                }
                e += 1
            }
            e = 0
            while e < n {
                if c.sel.y.mate.d[e] != 0 && c.sel.y.up.d[e] == 0 {
                    if c.sel.y.net.d[xy_find(c, e)] <= 0 {
                        xy_part(c, e)
                        again = true
                    }
                }
                e += 1
            }
        }
    }
    mut left = 0
    mut e = 0
    while e < n {
        left += b2i(c.sel.y.mate.d[e] != 0)
        e += 1
    }
    return left / 2
}

// ---- doing it: c.s holds the old instructions under their numbers, new ones behind them ---------------------------------
fn xy_before(mut c: X64, at: int, e: int) {
    ints_push(c.sel.y.next, 0)
    if c.sel.y.last.d[at] == 0 { c.sel.y.first.d[at] = e + 1 } else { c.sel.y.next.d[c.sel.y.last.d[at] - 1 - c.p.cnt] = e + 1 }
    c.sel.y.last.d[at] = e + 1
}

fn xy_new(mut c: X64, at: int, w: int, f: int, d: int, n: int, m: int, y: int) -> int {
    let e = xi_add(c.s, w, f + XR_D() + XR_IMM(), d, n, m, NONE(), c.p.v[at])
    c.s.y[e] = y
    xy_before(c, at, e)
    return e
}

// Register r as 16 bytes, to be read by instruction `at`
fn xy_half(mut c: X64, r: int, at: int) -> int {
    if r < VIRT() { return r }
    let v = r - VIRT()
    if c.sel.y.upper.d[v] != 0 { return c.sel.y.whole.d[v] }
    if c.sel.y.lower.d[v] == 0 { return r }
    let d = xnew_v(c)
    // The result stands in r/m
    xy_new(c, at, XW_EXTRACTF(), XR_N() + XR_RMD(), d, c.sel.y.whole.d[c.sel.y.lower.d[v] - 1], NONE(), 1)
    return d
}

// The registers x and y as halves of one, to be read by instruction `at`
fn xy_both(mut c: X64, x: int, y: int, at: int) -> int {
    if xy_are(c, x, y) { return c.sel.y.whole.d[x - VIRT()] }
    if x == y {
        let v = x - VIRT()
        if !xy_paired(c, x) && (xy_freq(c, at) >= c.b.freq.d[c.sel.y.defb.d[v]] || xy_all_lanes(c, x)) {
            if c.sel.y.twice.d[v] == 0 { c.sel.y.twice.d[v] = xy_twice(c, x) + 1 }
            return c.sel.y.twice.d[v] - 1
        }
    }
    if xy_across(c, x, y) {
        let d = vreg_new(c.t, 3)
        xy_new(c, at, XW_PERM2F(), XR_N() + XR_M() + XR_MOK(), d, c.sel.y.whole.d[c.sel.y.lower.d[x - VIRT()] - 1], c.sel.y.whole.d[y - VIRT()], 0x21)
        return d
    }
    let a = xy_half(c, x, at)
    let b = if x == y { a } else { xy_half(c, y, at) }
    let d = vreg_new(c.t, 3)
    xy_new(c, at, XW_INSERTF(), XR_N() + XR_M() + XR_MOK(), d, a, b, 1)
    return d
}

// Register x in both halves, made where x is made
fn xy_twice(mut c: X64, x: int) -> int {
    let v = x - VIRT()
    let d = vreg_new(c.t, 3)
    let i = c.sel.y.def.d[v] - 1
    let at = if i >= 0 { i + 1 } else { c.sp.at.d[c.b.sp.d[c.sel.y.defb.d[v]]] }
    if xy_all_lanes(c, x) {
        let e = xi_add(c.s, XW_BROADCASTSD(), c.s.f[i], d, NONE(), c.s.m[i], NONE(), c.p.v[i])
        c.s.i[e] = c.s.i[i]
        c.s.k[e] = c.s.k[i]
        c.s.x[e] = c.s.x[i]
        c.s.r[e] = c.s.r[i]
        xy_before(c, at, e)
        c.s.f[i] = xk_of(XK_DEAD())
        return d
    }
    if i >= 0 {
        if xi_kind(c.p.f[i]) == XK_FLT() {
            // An operation on 128 bits clears the upper half
            if c.p.x[i] == 0 && c.p.y[i] != 3 {
                let e = xi_add(c.s, 0, XR_D() + xk_of(XK_FLT()), d, NONE(), NONE(), NONE(), c.p.v[i])
                c.s.y[e] = 2
                xy_before(c, at, e)
                return d
            }
            if c.p.y[i] == 3 {
                let e = xi_add(c.s, XW_BROADCASTF(), XR_D() + XR_MEM(), d, NONE(), NONE(), NONE(), c.p.v[i])
                c.s.k[e] = AS_LIT() << 4
                c.s.r[e] = c.p.x[i]
                xy_before(c, at, e)
                return d
            }
        }
    }
    xy_new(c, at, XW_INSERTF(), XR_N() + XR_M() + XR_MOK(), d, x, x, 1)
    return d
}

// Two accesses at the place `at`: the lower half as 16 bytes, the upper one with vinsertf128 or vextractf128
fn xy_join_split(mut c: X64, lo: int, hi: int, at: int) {
    let f = c.p.f[lo]
    let load = (f & XR_D()) != 0
    let whole = if load { c.sel.y.whole.d[c.p.d[lo] - VIRT()] } else { xy_both(c, c.p.n[lo], c.p.n[hi], at) }
    let low = if load { xnew_v(c) } else { whole }
    let e = xi_add(c.s, c.p.w[lo], f, if load { low } else { NONE() }, if load { NONE() } else { low }, c.p.m[lo], NONE(), c.p.v[lo])
    c.s.i[e] = c.p.i[lo]
    c.s.k[e] = c.p.k[lo]
    c.s.r[e] = c.p.r[lo]
    c.s.x[e] = c.p.x[lo]
    xy_before(c, at, e)
    c.s.w[at] = if load { XW_INSERTF() } else { XW_EXTRACTF() }
    c.s.f[at] = f + XR_IMM() + (if load { XR_N() } else { 0 })
    c.s.n[at] = low
    if load { c.s.d[at] = whole }
    c.s.x[at] = c.p.x[hi]
    c.s.y[at] = 1
    c.s.f[min2(lo, hi)] = xk_of(XK_DEAD())
}

// The later instruction does the work of both, the earlier one is gone (its kind becomes XK_DEAD)
fn xy_join(mut c: X64, lo: int) {
    let hi = c.sel.y.mate.d[lo] - 1
    let at = max2(lo, hi)
    let f = c.p.f[lo]
    if xy_is_split(c, lo, hi) {
        xy_join_split(c, lo, hi, at)
        return
    }
    if (f & XR_N()) != 0 { let operand = xy_both(c, c.p.n[lo], c.p.n[hi], at) ; c.s.n[at] = operand }
    if (f & XR_MEM()) != 0 { c.s.x[at] = c.p.x[lo] } else if (f & XR_M()) != 0 { let operand = xy_both(c, c.p.m[lo], c.p.m[hi], at) ; c.s.m[at] = operand }
    if (f & XR_A()) != 0 { let operand = xy_both(c, c.p.a[lo], c.p.a[hi], at) ; c.s.a[at] = operand }
    if (f & XR_D()) != 0 { c.s.d[at] = c.sel.y.whole.d[c.p.d[lo] - VIRT()] }
    let kind = xi_kind(f)
    if kind == XK_FMA() { c.s.q[at] = c.p.q[lo] + 16 }
    if kind == XK_OP() {
        c.s.w[at] = c.p.w[lo] + XW_L()
        if (f & XR_IMM()) != 0 { c.s.y[at] = xy_number(c.p.w[lo], c.p.y[lo]) }
    }
    c.s.f[min2(lo, hi)] = xk_of(XK_DEAD())
}

// Is instruction j a test whether any bit of low | high is set, where both are the halves of one register? The answer is the `or`, which
// nobody else reads, or -1
fn xy_any(c: X64, j: int) -> int {
    let r = c.p.n[j]
    if c.p.w[j] != XW_PTEST() || (c.p.f[j] & (XR_N() + XR_M() + XR_MEM())) != XR_N() + XR_M() || c.p.m[j] != r || r < VIRT() { return 0 - 1 }
    let i = c.sel.y.def.d[r - VIRT()] - 1
    if i < 0 || c.sel.y.mate.d[i] != 0 || c.sel.y.blk.d[i] != c.sel.y.blk.d[j] { return 0 - 1 }
    if c.p.w[i] != xw_int(XI_OR()) || (c.p.f[i] & (XR_N() + XR_M() + XR_MEM())) != XR_N() + XR_M() { return 0 - 1 }
    if !xy_are(c, c.p.n[i], c.p.m[i]) && !xy_are(c, c.p.m[i], c.p.n[i]) { return 0 - 1 }
    mut u = c.sel.y.use.d[r - VIRT()]
    while u != 0 {
        if c.sel.y.who.d[u - 1] != j { return 0 - 1 }
        u = c.sel.y.unx.d[u - 1]
    }
    return i
}

// An instruction that is no part of a pair reads halves
fn xy_single(mut c: X64, i: int) {
    let f = c.p.f[i]
    let kind = xi_kind(f)
    let any = xy_any(c, i)
    if any >= 0 {
        // The whole register is asked at once
        let v = c.p.n[any] - VIRT()
        let whole = if c.sel.y.upper.d[v] != 0 { c.sel.y.whole.d[v] } else { c.sel.y.whole.d[c.sel.y.lower.d[v] - 1] }
        c.s.n[i] = whole
        c.s.m[i] = whole
        c.s.w[i] = c.p.w[i] + XW_L()
        return
    }
    if c.p.w[i] == xw_int(XI_OR()) && (f & XR_D()) != 0 {
        let u = if c.p.d[i] >= VIRT() { c.sel.y.use.d[c.p.d[i] - VIRT()] } else { 0 }
        if u != 0 {
            let j = c.sel.y.who.d[u - 1]
            if j >= 0 { if xy_any(c, j) == i { c.s.f[i] = xk_of(XK_DEAD()) ; return } }
        }
    }
    if kind == XK_CALL() || kind == XK_FIX() || kind == XK_LOOP() {
        let row = c.p.q[i]
        let from = c.c.list.d[row]
        mut j = from
        while j < from + c.c.count.d[row] {
            c.l.src.d[j] = xy_half(c, c.l.src.d[j], i)
            j += 1
        }
    }
    if kind == XK_DEFS() { return }
    if kind == XK_RET() {
        mut j = c.p.x[i]
        while j < c.p.x[i] + c.p.y[i] {
            c.l.src.d[j] = xy_half(c, c.l.src.d[j], i)
            j += 1
        }
        return
    }
    if (f & XR_N()) != 0 { let operand = xy_half(c, c.p.n[i], i) ; c.s.n[i] = operand }
    if (f & (XR_M() + XR_MEM())) == XR_M() { let operand = if (f & XR_N()) != 0 && c.p.m[i] == c.p.n[i] { c.s.n[i] } else { xy_half(c, c.p.m[i], i) } ; c.s.m[i] = operand }
    if (f & XR_A()) != 0 && (f & XR_AW()) == 0 { let operand = xy_half(c, c.p.a[i], i) ; c.s.a[i] = operand }
}

fn xy_phis(mut c: X64, b: int) {
    let from = c.b.phat.d[b]
    let end = from + c.b.phn.d[b]
    mut to = from
    mut p = from
    while p < end {
        let e = c.p.cnt + p
        let pair = c.sel.y.mate.d[e] != 0
        if !(pair && c.sel.y.up.d[e] == 1) {
            let q = if pair { c.sel.y.mate.d[e] - 1 - c.p.cnt } else { p }
            mut j = 0
            while j < c.b.pn.d[b] {
                let row = c.h.at.d[p] + j
                let at = xy_leave(c, c.b.pred.d[c.b.pat.d[b] + j])
                let x = c.h.arg.d[row]
                if pair {
                    let y = c.h.arg.d[c.h.at.d[q] + j]
                    if x >= VIRT() && y >= VIRT() { c.h.arg.d[row] = xy_both(c, x, y, at) }
                    else if c.k.kind.d[0 - 2 - x] == KC_UNDEF() { c.h.arg.d[row] = y }
                } else { c.h.arg.d[row] = xy_half(c, x, at) }
                j += 1
            }
            c.sel.y.work.d[to - from] = p
            to += 1
        }
        p += 1
    }
    mut k = from
    while k < to {
        let r = c.sel.y.work.d[k - from]
        let pair = c.sel.y.mate.d[c.p.cnt + r] != 0
        c.h.v.d[k] = c.h.v.d[r]
        c.h.at.d[k] = c.h.at.d[r]
        c.h.reg.d[k] = if pair { c.sel.y.whole.d[c.h.reg.d[r] - VIRT()] } else { c.h.reg.d[r] }
        k += 1
    }
    c.b.phn.d[b] = to - from
}

fn xy_rewrite(mut c: X64) {
    let n = c.p.cnt
    c.s.cnt = 0
    mut i = 0
    while i < n {
        xi_move(c.s, c.p, i)
        i += 1
    }
    ints_fill(c.sel.y.first, n + 1, 0)
    ints_fill(c.sel.y.last, n + 1, 0)
    c.sel.y.next.n = 0
    i = 0
    while i < c.sel.y.mate.n {
        if c.sel.y.mate.d[i] != 0 && c.sel.y.up.d[i] == 0 {
            let r = xy_result(c, i)
            if r >= VIRT() { c.sel.y.whole.d[r - VIRT()] = vreg_new(c.t, 3) }
        }
        i += 1
    }
    i = 0
    while i < n {
        if c.sel.y.mate.d[i] == 0 { xy_single(c, i) } else if c.sel.y.up.d[i] == 0 { xy_join(c, i) }
        i += 1
    }
    ints_fill(c.sel.y.work, c.h.v.n, 0)
    mut b = 0
    while b < c.b.nrir {
        if c.b.phn.d[b] > 0 { xy_phis(c, b) }
        b += 1
    }
}

// Row i of p behind the last one of s
fn xi_move(mut s: Xi, p: Xi, i: int) {
    let e = xi_add(s, p.w[i], p.f[i], p.d[i], p.n[i], p.m[i], p.a[i], p.v[i])
    s.i[e] = p.i[i]
    s.k[e] = p.k[i]
    s.x[e] = p.x[i]
    s.r[e] = p.r[i]
    s.y[e] = p.y[i]
    s.c[e] = p.c[i]
    s.q[e] = p.q[i]
}

// The program in its new order. The spans stay, without what is gone and with what is new. One that gets too long is
// divided from its start, because the branches at the end of a block have to stay together
fn xy_order(mut c: X64) {
    let spans = c.sp.cnt
    let n = c.p.cnt
    c.near.n = 0
    mut s = 0
    while s < spans {
        ints_push(c.near, c.sp.at.d[s])
        ints_push(c.near, c.sp.n.d[s])
        ints_push(c.near, c.sp.block.d[s])
        s += 1
    }
    c.p.cnt = 0
    c.sp.cnt = 0
    c.sp.at.n = 0
    c.sp.n.n = 0
    c.sp.block.n = 0
    s = 0
    while s < spans {
        let b = c.near.d[3 * s + 2]
        if s == c.b.sp.d[b] {
            c.sel.y.net.d[0] = c.sp.cnt
        }
        c.work.n = 0
        mut i = c.near.d[3 * s]
        let end = i + c.near.d[3 * s + 1]
        while i < end {
            mut e = c.sel.y.first.d[i]
            while e != 0 {
                ints_push(c.work, e - 1)
                e = c.sel.y.next.d[e - 1 - n]
            }
            if xi_kind(c.s.f[i]) == XK_CALL() && c.work.n > 0 {
                xy_span(c, b, 0, c.work.n)
                c.work.n = 0
            }
            if c.s.f[i] != xk_of(XK_DEAD()) || (c.s.w[i] == 0 && c.sel.y.mate.d[i] == 0 && c.s.d[i] < VIRT()) { ints_push(c.work, i) }
            i += 1
        }
        if c.work.n > 0 { xy_span(c, b, 0, c.work.n) }
        s += 1
        let more = if s < spans { c.near.d[3 * s + 2] == b } else { false }
        if !more {
            c.b.spn.d[b] = c.sp.cnt - c.sel.y.net.d[0]
            c.b.sp.d[b] = c.sel.y.net.d[0]
        }
    }
    c.near.n = 0
}

fn xy_span(mut c: X64, b: int, from: int, end: int) {
    mut i = from
    while i < end {
        let left = end - i
        let size = if left <= SPAN_SIZE() { left } else { min2(left - SPAN_SIZE(), SPAN_SIZE()) }
        xspan_new(c, b)
        mut k = 0
        while k < size {
            xi_move(c.p, c.s, c.work.d[i + k])
            k += 1
        }
        c.sp.n.d[c.sp.cnt - 1] = size
        i += size
    }
}

// Joins the pairs of the function in c.p
fn xpair_function(mut c: X64, m: Ir) {
    c.sel.wide = 0
    mut some = false
    mut b = 0
    while b < c.b.nrir {
        if c.b.head.d[b] >= 0 { some = true }
        b += 1
    }
    if !some { return }
    some = false
    mut v = 0
    while v < c.t.kind.n {
        if c.t.kind.d[v] == 2 { some = true }
        v += 1
    }
    if !some { return }
    xy_scan(c)
    some = false
    b = 0
    while b < c.b.nrir {
        if c.b.head.d[b] >= 0 {
            if xy_unfold(c, m, b) { some = true }
        }
        b += 1
    }
    if some { xy_scan(c) }
    b = 0
    while b < c.b.nrir {
        if c.b.head.d[b] >= 0 { xy_seeds(c, b) }
        b += 1
    }
    b = 0
    while b < c.b.nrir {
        if c.b.head.d[b] >= 0 { xy_phi_seeds(c, b) }
        b += 1
    }
    if xy_settle(c, m) == 0 { return }
    c.sel.wide = 1
    xy_rewrite(c)
    xy_order(c)
}
