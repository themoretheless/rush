// The frame of a function: what lies where, in which blocks it exists, how it comes
// and goes.
//
// From sp upwards: arguments for calls, places of values and slots of the program,
// saved registers with the record of x29 and x30 in front. A small frame without
// arguments has the saved registers at the bottom, so that one instruction makes the
// room and the record. A function without calls that needs only a few places uses the
// 128 bytes below sp, which nobody else touches; on Linux handlers of signals do.

struct Frame {
    width: Ints, off: Ints,             // places of values: bytes, offset from base
    calls: int, record: int, red: int,
    kept: int,                          // registers of the caller that are used here
    area: int, base: int, saves: int, size: int,
    two: int,                           // saved registers on top, sp moves in two steps
    align: int,                         // more than 16: sp itself is rounded down
    on: int,                            // while code is written: does the frame exist here?
    has: Ints                           // by block
}

fn frame_new() -> Frame {
    return Frame { width: ints_new(32), off: ints_new(32), calls: 0, record: 0, red: 0, kept: 0, area: 0, base: 0, saves: 0, size: 0, two: 0, align: 16, on: 0, has: ints_new(64) }
}

fn frame_slot(mut c: A64, kind: int) -> int {
    ints_push(c.frame.off, 0)
    return ints_push(c.frame.width, if kind == 2 { 16 } else { 8 })
}

fn KEPT_X() -> int { return 0x1FF80000 }
fn KEPT_D() -> int { return 255 << 40 }

fn round_up(x: int, to: int) -> int { return (x + to - 1) & (0 - to) }

// Registers that are really in use at the end, those of short stays included
fn frame_used(c: A64) -> int {
    mut used = 0
    mut p = 0
    while p < c.ra.p.reg.n {
        if c.ra.p.reg.d[p] >= 0 && c.ra.p.n.d[p] > 0 { used = bor(used, 1 << c.ra.p.reg.d[p]) }
        p += 1
    }
    return used
}

fn frame_plan(mut c: A64) {
    c.ra.used = frame_used(c)
    c.frame.kept = c.ra.used & (KEPT_X() + KEPT_D())
    c.frame.calls = c.sel.calls
    c.frame.area = 0
    mut i = 0
    while i < c.c.area.n {
        c.frame.area = max2(c.frame.area, c.c.area.d[i])
        i += 1
    }
    // Large places first, then small ones, then what the program asked for
    mut at = 0
    mut size = 16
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
    c.frame.red = b2i(!c.sel.linux && c.frame.record == 0 && c.frame.kept == 0 && room > 0 && room <= 96)
    c.frame.saves = 16 * c.frame.record + round_up(8 * pop64(c.frame.kept & KEPT_X()), 16) + round_up(8 * pop64(c.frame.kept & KEPT_D()), 16)
    c.frame.size = c.frame.saves + room + c.frame.area
    c.frame.two = b2i(c.frame.size > 504 || c.frame.area > 0 || c.frame.align > 16)
    c.frame.base = if c.frame.two == 1 { c.frame.area } else { c.frame.saves }
    if c.frame.red == 1 {
        c.frame.base = 0 - room
        c.frame.size = 0
    }
}

// ---- in which blocks -----------------------------------------------------------------------
fn frame_mark(mut c: A64, a: int) {
    c.ra.g.zero.d[c.sp.block.d[c.ra.t.span.d[a]]] = CUT_NEVER()
}

fn frame_calls(mut c: A64) {
    mut s = 0
    while s < c.sp.cnt {
        if (c.p.f[c.sp.at.d[s]] >> KIND_SHIFT()) == MK_CALL() { c.ra.g.zero.d[c.sp.block.d[s]] = CUT_NEVER() }
        s += 1
    }
}

fn frame_needs(mut c: A64) {
    frame_calls(c)
    mut p = 0
    while p < c.ra.p.web.n {
        let w = c.ra.p.web.d[p]
        let r = c.ra.p.reg.d[p]
        // A value stored where it is defined stays in the frame all its life
        if is_kept(r) || (c.ra.w.slot.d[w] > 0 && (r < 0 || c.ra.w.early.d[w] == 1)) {
            mut a = c.ra.p.first.d[p]
            while a != 0 {
                frame_mark(c, a - 1)
                a = c.ra.t.pnext.d[a - 1]
            }
        }
        p += 1
    }
}

// What it costs to make and to remove the frame on every way between blocks, at the entry and
// at the exits. Returns the cost of a frame that is there all the time
fn frame_ways(mut c: A64) -> int {
    c.ra.g.one.d[0] = c.b.freq.d[0]
    mut all = c.b.freq.d[0]
    mut b = 0
    while b < c.b.n {
        let s = c.b.sp.d[b] + c.b.spn.d[b] - 1
        if (c.p.f[c.sp.at.d[s] + c.sp.n.d[s] - 1] >> KIND_SHIFT()) == MK_RET() {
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

// The frame exists where it must, and beyond that only where making and removing it
// would run more often. Every edge can hold that code: critical ones have a block
fn frame_blocks(mut c: A64) {
    ints_fill(c.frame.has, c.b.n, 0)
    if c.frame.size == 0 { return }
    if c.z.size.n > 0 {
        ints_fill(c.frame.has, c.b.n, 1)
        return
    }
    cut_begin(c.ra.g, c.b.n)
    frame_needs(c)
    frame_ways(c)
    cut_plan(c.ra.g)
    cut_solve(c.ra.g)
    mut b = 0
    while b < c.b.n {
        c.frame.has.d[b] = cut_label(c.ra.g, b)
        b += 1
    }
}

// ---- making and removing it -------------------------------------------------------------------
fn SP() -> int { return 31 }

// sp = sp - n. Below every stack lies 1 MiB of addresses without memory, so an overflow is
// found by the first access. Only a frame that could step over them touches the stack on the way
fn frame_lower(mut c: A64, n: int) {
    mut left = n
    if left >= 1 << 20 {
        out_int(c, 16, left >> 14, 1)
        out_word(c, enc_addi(2, 1, 16384) + (SP() << 5) + SP())
        out_word(c, enc_store(M_I64()) + (SP() << 5) + 31)
        out_word(c, enc_addi(3, 1, 1) + (16 << 5) + 16)
        out_word(c, W_BCC() + CC_NE() + (((0 - 3) & 0x7FFFF) << 5))
        left = left & 16383
    }
    if left >= 4096 { out_word(c, enc_addi(2, 1, left & ~4095) + (SP() << 5) + SP()) }
    if (left & 4095) > 0 { out_word(c, enc_addi(2, 1, left & 4095) + (SP() << 5) + SP()) }
}

fn frame_raise(mut c: A64, n: int) {
    if n >= 0x1000000 {
        out_int(c, 16, n, 1)
        out_word(c, enc_addx(0, 1, 3, 0) + (16 << 16) + (SP() << 5) + SP())
        return
    }
    if n >= 4096 { out_word(c, enc_addi(0, 1, n & ~4095) + (SP() << 5) + SP()) }
    if (n & 4095) > 0 { out_word(c, enc_addi(0, 1, n & 4095) + (SP() << 5) + SP()) }
}

// Stores or loads the saved registers in pairs. The pair at the bottom moves sp by step
// bytes: before all others when storing, after them when loading
fn frame_saved(mut c: A64, load: int, step: int) {
    c.work.n = 0
    if c.frame.record == 1 {
        ints_push(c.work, 29)
        ints_push(c.work, 30)
    }
    mut class = 0
    while class < 2 {
        mut left = c.frame.kept & (if class == 0 { KEPT_X() } else { KEPT_D() })
        while left != 0 {
            ints_push(c.work, ctz64(left))
            left = left & (left - 1)
        }
        if (c.work.n & 1) == 1 { ints_push(c.work, NONE()) }
        class += 1
    }
    if load == 0 { frame_pair(c, 0, 0, step) }
    mut i = 2
    while i < c.work.n {
        frame_pair(c, i, load, 0)
        i += 2
    }
    if load == 1 { frame_pair(c, 0, 1, step) }
}

fn frame_pair(mut c: A64, i: int, load: int, step: int) {
    let r1 = c.work.d[i] & 31
    let v = b2i(c.work.d[i] >= 32)
    if c.work.d[i + 1] == NONE() {
        let f = if v == 1 { M_F64() } else { M_I64() }
        let w = if load == 1 { enc_load(f, 0) } else { enc_store(f) }
        let at = if step == 0 { mem_disp(w, 8 * i, 3) } else if step > 255 { w } else if load == 1 { mem_post(w, step) } else { mem_pre(w, 0 - step) }
        if step > 255 && load == 0 { out_word(c, enc_addi(2, 1, step) + (SP() << 5) + SP()) }
        out_word(c, at + (SP() << 5) + r1)
        if step > 255 && load == 1 { out_word(c, enc_addi(0, 1, step) + (SP() << 5) + SP()) }
        return
    }
    let imm = if step == 0 { i } else if load == 1 { step / 8 } else { 0 - step / 8 }
    let w = enc_pair(1 + 2 * v, load, imm) + ((c.work.d[i + 1] & 31) << 10) + (SP() << 5) + r1
    out_word(c, if step == 0 { w } else if load == 1 { pair_post(w) } else { pair_pre(w) })
}

fn frame_make(mut c: A64) {
    c.frame.on = 1
    let rest = c.frame.size - c.frame.saves
    if c.frame.saves == 0 {
        frame_lower(c, rest)
        return
    }
    frame_saved(c, 0, if c.frame.two == 1 { c.frame.saves } else { c.frame.size })
    if c.frame.record == 1 { out_word(c, enc_addi(0, 1, 0) + (SP() << 5) + 29) }
    if c.frame.two == 0 { return }
    if c.frame.align > 16 {
        frame_lower(c, rest + c.frame.align - 16)
        out_word(c, enc_addi(0, 1, 0) + (SP() << 5) + 16)
        out_word(c, enc_logi(0, 1, logic_code(0 - c.frame.align, 1)) + (16 << 5) + SP())
        return
    }
    frame_lower(c, rest)
}

fn frame_remove(mut c: A64) {
    c.frame.on = 0
    let rest = c.frame.size - c.frame.saves
    if c.frame.saves == 0 {
        frame_raise(c, rest)
        return
    }
    if c.frame.align > 16 { out_word(c, enc_addi(0, 1, 0) + (29 << 5) + SP()) }
    else if c.frame.two == 1 { frame_raise(c, rest) }
    frame_saved(c, 1, if c.frame.two == 1 { c.frame.saves } else { c.frame.size })
}
