// The frame of a function on x86-64.
//
// From rsp upwards: arguments for calls, places of values, slots of the program, saved registers, and in functions that call
// something the record of rbp and the return address. Where the system leaves the 128 bytes below rsp alone, a function without
// calls that needs only a few places uses them: the first eight stay free for a push. Windows does not leave them alone.

struct XFrame {
    width: Ints, off: Ints,             // places of values: bytes, offset from base
    calls: int, record: int, red: int,
    kept: int,                          // registers of the caller that are used here
    area: int, base: int,               // base: from rsp to the first place
    below: int,                         // 1 = nobody else touches the 128 bytes below rsp
    lower: int,                         // what is taken from rsp behind the pushes
    size: int,                          // from rsp to the return address
    align: int,                         // more than 16: rsp itself is rounded down
    on: int,                            // while code is written: does the frame exist here?
    moved: int,                         // while code is written: how much lower rsp is for a moment
    has: Ints                           // by block
}

fn xframe_new() -> XFrame {
    return XFrame { width: ints_new(32), off: ints_new(32), calls: 0, record: 0, red: 0, kept: 0, area: 0, base: 0, below: 0, lower: 0, size: 0, align: 16, on: 0, moved: 0, has: ints_new(64) }
}

fn XKEPT() -> int { return 0xF028 }     // rbx rbp r12..r15

fn xframe_plan(mut c: X64) {
    c.ra.used = xframe_used(c)
    c.frame.kept = c.ra.used & XKEPT()
    c.frame.calls = c.sel.calls
    c.frame.area = 0
    mut i = 0
    while i < c.c.area.n {
        c.frame.area = max2(c.frame.area, c.c.area.d[i])
        i += 1
    }
    // Large places first, then small ones, then what the program asked for
    mut at = 0
    mut size = 32
    while size >= 8 {
        i = 0
        while i < c.frame.width.n {
            if c.frame.width.d[i] == size {
                c.frame.off.d[i] = at
                at += size
            }
            i += 1
        }
        size -= 8
    }
    c.frame.align = 16
    i = 0
    while i < c.z.size.n {
        at = round_up(at, max2(c.z.align.d[i], 1))
        c.z.off.d[i] = at
        at += c.z.size.d[i]
        c.frame.align = max2(c.frame.align, c.z.align.d[i])
        i += 1
    }
    let room = round_up(at, 16)
    c.frame.record = b2i(c.frame.calls > 0 || c.frame.align > 16)
    c.frame.red = b2i(c.frame.below == 1 && c.frame.record == 0 && c.frame.kept == 0 && room > 0 && room <= 96)
    if c.frame.red == 1 {
        c.frame.base = 0 - 8 - room
        c.frame.lower = 0
        c.frame.size = 0
        return
    }
    let saves = 8 * (c.frame.record + pop64(c.frame.kept))
    c.frame.base = round_up(c.frame.area, c.frame.align)
    c.frame.lower = c.frame.base + room
    // The return address has already moved rsp away from a multiple of 16
    if (c.frame.lower > 0 || c.frame.record == 1) && ((saves + c.frame.lower) & 15) == 0 { c.frame.lower += 8 }
    c.frame.size = saves + c.frame.lower
}

// The frame exists where it must, and beyond that only where making and removing it
// would run more often. Every edge can hold that code: critical ones have a block
fn xframe_blocks(mut c: X64) {
    ints_fill(c.frame.has, c.b.n, 0)
    if c.frame.size == 0 { return }
    if c.z.size.n > 0 || c.frame.lower >= 1 << 20 {
        ints_fill(c.frame.has, c.b.n, 1)
        return
    }
    cut_begin(c.ra.g, c.b.n)
    xframe_needs(c)
    xframe_ways(c)
    cut_plan(c.ra.g)
    cut_solve(c.ra.g)
    mut b = 0
    while b < c.b.n {
        c.frame.has.d[b] = cut_label(c.ra.g, b)
        b += 1
    }
}

// ---- in which blocks -----------------------------------------------------------------------
fn xframe_slot(mut c: X64, kind: int) -> int {
    ints_push(c.frame.off, 0)
    return ints_push(c.frame.width, if kind == 3 { 32 } else if kind == 2 { 16 } else { 8 })
}

fn xframe_used(c: X64) -> int {
    mut used = 0
    mut p = 0
    while p < c.ra.p.reg.n {
        if c.ra.p.reg.d[p] >= 0 && c.ra.p.n.d[p] > 0 { used = bor(used, 1 << c.ra.p.reg.d[p]) }
        p += 1
    }
    return used
}

fn xframe_mark(mut c: X64, a: int) {
    c.ra.g.zero.d[c.sp.block.d[c.ra.t.span.d[a]]] = CUT_NEVER()
}

fn xframe_calls(mut c: X64) {
    mut s = 0
    while s < c.sp.cnt {
        if xi_kind(c.p.f[c.sp.at.d[s]]) == XK_CALL() { c.ra.g.zero.d[c.sp.block.d[s]] = CUT_NEVER() }
        s += 1
    }
}

fn xframe_needs(mut c: X64) {
    xframe_calls(c)
    mut p = 0
    while p < c.ra.p.web.n {
        let w = c.ra.p.web.d[p]
        let r = c.ra.p.reg.d[p]
        // A value stored where it is defined stays in the frame all its life
        if xis_kept(r) || (c.ra.w.slot.d[w] > 0 && (r < 0 || c.ra.w.early.d[w] == 1)) {
            mut a = c.ra.p.first.d[p]
            while a != 0 {
                xframe_mark(c, a - 1)
                a = c.ra.t.pnext.d[a - 1]
            }
        }
        p += 1
    }
}

fn xframe_ways(mut c: X64) -> int {
    c.ra.g.one.d[0] = c.b.freq.d[0]
    mut all = c.b.freq.d[0]
    mut b = 0
    while b < c.b.n {
        let s = c.b.sp.d[b] + c.b.spn.d[b] - 1
        if xi_kind(c.p.f[c.sp.at.d[s] + c.sp.n.d[s] - 1]) == XK_RET() {
            c.ra.g.one.d[b] += c.b.freq.d[b]
            all += c.b.freq.d[b]
        }
        mut j = 0
        while j < c.b.sn.d[b] {
            let t = c.b.succ.d[c.b.sat.d[b] + j]
            let f = edge_freq(c.b, b, t) + 1
            if t != b { cut_edge(c.ra.g, b, t, f, f) }
            j += 1
        }
        b += 1
    }
    return all
}

// ---- making and removing it -------------------------------------------------------------------
// Below every stack lies 1 MiB of addresses without memory, so an overflow is found by the first access. Only a frame that
// could step over them touches the stack on the way; such a frame is made at the entry, where r11 is free
fn xframe_lower(mut c: X64, n: int) {
    if n >= 1 << 20 {
        xe_mov_imm(c.out.b, 11, n >> 14)
        let top = c.out.b.n
        xe_alu_imm(c.out.b, XA_SUB(), 1, RSP(), 16384)
        c.out.am.base = RSP()
        c.out.am.index = 0 - 1
        c.out.am.disp = 0
        c.out.am.rip = 0
        xe_rm(c.out.b, XW_TEST(), RAX(), 0, c.out.am)
        xe_alu_imm(c.out.b, XA_SUB(), 0, 11, 1)
        put(c.out.b, 0x75)
        put(c.out.b, top - (c.out.b.n + 1))
        if (n & 16383) > 0 { xe_alu_imm(c.out.b, XA_SUB(), 1, RSP(), n & 16383) }
        return
    }
    if n > 0 { xe_alu_imm(c.out.b, XA_SUB(), 1, RSP(), n) }
}

// The saved registers, the one next to the return address first: rbp, then rbx r12 r13 r14 r15
fn xframe_list(mut c: X64) {
    c.work.n = 0
    if c.frame.record == 1 || (c.frame.kept & (1 << RBP())) != 0 { ints_push(c.work, RBP()) }
    mut left = c.frame.kept & (XKEPT() - (1 << RBP()))
    while left != 0 {
        ints_push(c.work, ctz64(left))
        left = left & (left - 1)
    }
}

fn xframe_make(mut c: X64) {
    c.frame.on = 1
    xframe_list(c)
    mut i = 0
    while i < c.work.n {
        xe_push(c.out.b, c.work.d[i])
        if i == 0 && c.frame.record == 1 { xe_mov(c.out.b, 1, RBP(), RSP()) }
        i += 1
    }
    xframe_lower(c, c.frame.lower)
    if c.frame.align > 16 { xe_alu_imm(c.out.b, XA_AND(), 1, RSP(), 0 - c.frame.align) }
}

fn xframe_remove(mut c: X64) {
    c.frame.on = 0
    xframe_list(c)
    if c.frame.align > 16 {
        c.out.am.base = RBP()
        c.out.am.index = 0 - 1
        c.out.am.disp = 0 - 8 * (c.work.n - 1)
        c.out.am.rip = 0
        xe_rm(c.out.b, XW_LEA() + XW_W(), RSP(), 0, c.out.am)
    } else if c.frame.lower > 0 { xe_alu_imm(c.out.b, XA_ADD(), 1, RSP(), c.frame.lower) }
    mut i = c.work.n - 1
    while i >= 0 {
        xe_pop(c.out.b, c.work.d[i])
        i -= 1
    }
}
