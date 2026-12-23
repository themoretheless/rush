// Blocks, jumps and the values that jumps carry for phis; copies of memory. See ptx.r
//
// Labels: B12 a block, E3 a jump with values, T4 a failed check, L5 inside of a pattern.

fn ptx_label(mut o: Bytes, letter: int, n: int) {
    put(o, letter)
    put_int(o, n)
}

fn ptx_place_label(mut o: Bytes, letter: int, n: int) {
    ptx_label(o, letter, n)
    put(o, 58)
    put(o, 10)
}

fn ptx_bra(mut p: Ptx, letter: int, n: int) {
    put_str(p.o, "	bra ")
    ptx_label(p.o, letter, n)
    ptx_end(p.o)
}

// Jump under a predicate, neg = when it is false
fn ptx_bra_if(mut p: Ptx, pred: int, neg: bool, letter: int, n: int) {
    put_str(p.o, if neg { "	@!" } else { "	@" })
    ptx_reg(p.o, RC_P(), pred)
    put_str(p.o, " bra ")
    ptx_label(p.o, letter, n)
    ptx_end(p.o)
}

fn ptx_block(mut p: Ptx, mut m: Ir, b: int, next: int) {
    ptx_place_label(p.o, 66, b)
    p.at.seen.n = 0
    mut v = m.blk.first[b]
    while v >= 0 && m.bad == 0 {
        if is_term(m, v) { ptx_leave(p, m, b, v, next) } else { ptx_ins(p, m, v) }
        v = m.ins.nx[v]
    }
}

// The last instruction of block b; next is the block that will be written after it
fn ptx_leave(mut p: Ptx, m: Ir, b: int, v: int, next: int) {
    let op = m.ins.op[v]
    if op == O_RET() {
        ptx_line(p, "	ret")
    } else if op == O_UNREACH() {
        ptx_line(p, "	exit")
    } else if op == O_TRAP() {
        ptx_bra(p, 84, p.t.site.n)
        ptx_note(p, m.ins.x[v], 0 - 1, 0 - 1, 0)
    } else if op == O_JMP() {
        ptx_go(p, m, b, m.ins.b[v], next)
    } else if op == O_BR() {
        ptx_branch(p, m, b, v, next)
    } else {
        ptx_switch(p, m, b, v)
    }
}

// ---- values for phis ---------------------------------------------------------------------------------------------------
fn ptx_has_phis(m: Ir, b: int) -> bool {
    let v = m.blk.first[b]
    if v < 0 { return false }
    return m.ins.op[v] == O_PHI()
}

// Collects what the phis of block `to` get from block `from`. The pairs of a phi stand in the order in which the
// predecessors were made, mostly the order in which they come here, so the search goes on where it stopped
fn ptx_carry(mut p: Ptx, m: Ir, from: int, to: int) {
    p.e.move_to.n = 0
    p.e.move_from.n = 0
    p.e.temp.n = 0
    mut v = m.blk.first[to]
    let n = m.ins.b[v]
    mut i = p.e.seek.d[to]
    while m.pool.d[m.ins.a[v] + 2 * i] != from { i = if i + 1 < n { i + 1 } else { 0 } }
    p.e.seek.d[to] = if i + 1 < n { i + 1 } else { 0 }
    while v >= 0 {
        if m.ins.op[v] != O_PHI() { break }
        mut j = i
        if m.pool.d[m.ins.a[v] + 2 * j] != from {
            j = 0
            while m.pool.d[m.ins.a[v] + 2 * j] != from { j += 1 }
        }
        let u = m.pool.d[m.ins.a[v] + 2 * j + 1]
        if u != v {
            ints_push(p.e.move_to, v)
            ints_push(p.e.move_from, u)
            ints_push(p.e.temp, 0 - 1)
        }
        v = m.ins.nx[v]
    }
}

fn ptx_move(mut p: Ptx, m: Ir, i: int) {
    let v = p.e.move_to.d[i]
    let u = p.e.move_from.d[i]
    let class = ptx_class(m.ins.ty[v])
    if p.space.d[v] == SP_ANY() && p.space.d[u] == SP_LOCAL() {
        put_str(p.o, "	cvta.local.u64 ")
    } else {
        ptx_mov(p.o, class)
    }
    ptx_reg(p.o, class, ptx_num(p, m, v))
    put_str(p.o, ", ")
    if p.e.temp.d[i] >= 0 { ptx_reg(p.o, class, p.e.temp.d[i]) } else { ptx_put(p, m, u) }
    ptx_end(p.o)
}

// All moves happen at once. A move may be written when nobody reads its target any more; what is left then are rings,
// one temporary opens each of them
fn ptx_moves(mut p: Ptx, m: Ir) {
    let n = p.e.move_to.n
    mut i = 0
    while i < n {
        p.e.row.d[p.e.move_to.d[i]] = i + 1
        i += 1
    }
    i = 0
    while i < n {
        if p.e.row.d[p.e.move_from.d[i]] != 0 { p.e.reads.d[p.e.move_from.d[i]] += 1 }
        i += 1
    }
    p.e.ready.n = 0
    i = n - 1
    while i >= 0 {
        if p.e.reads.d[p.e.move_to.d[i]] == 0 { ints_push(p.e.ready, i) }
        i -= 1
    }
    mut left = n
    i = 0
    while left > 0 {
        while p.e.ready.n > 0 {
            let k = ints_pop(p.e.ready)
            let u = p.e.move_from.d[k]
            ptx_move(p, m, k)
            left -= 1
            p.e.row.d[p.e.move_to.d[k]] = 0
            if p.e.row.d[u] != 0 {
                p.e.reads.d[u] -= 1
                if p.e.reads.d[u] == 0 { ints_push(p.e.ready, p.e.row.d[u] - 1) }
            }
        }
        if left > 0 {
            while p.e.row.d[p.e.move_to.d[i]] == 0 { i += 1 }
            ptx_open_ring(p, m, i)
        }
    }
}

// Saves the target of move i, whose only reader is somewhere on the ring
fn ptx_open_ring(mut p: Ptx, m: Ir, i: int) {
    let v = p.e.move_to.d[i]
    let class = ptx_class(m.ins.ty[v])
    let t = ptx_new_reg(p, class)
    ptx_mov(p.o, class)
    ptx_reg(p.o, class, t)
    put_str(p.o, ", ")
    ptx_reg(p.o, class, ptx_num(p, m, v))
    ptx_end(p.o)
    mut j = i
    while p.e.move_from.d[j] != v { j = p.e.row.d[p.e.move_from.d[j]] - 1 }
    p.e.temp.d[j] = t
    p.e.reads.d[v] = 0
    ints_push(p.e.ready, i)
}

// ---- jumps --------------------------------------------------------------------------------------------------------------
// From block b to block `to` with its values
fn ptx_go(mut p: Ptx, m: Ir, b: int, to: int, next: int) {
    if ptx_has_phis(m, to) {
        ptx_carry(p, m, b, to)
        ptx_moves(p, m)
    }
    if to != next { ptx_bra(p, 66, to) }
}

fn ptx_branch(mut p: Ptx, m: Ir, b: int, v: int, next: int) {
    let yes = m.ins.b[v]
    let no = m.ins.c[v]
    if yes == no {
        ptx_go(p, m, b, yes, next)
        return
    }
    let cond = ptx_truth(p, m, m.ins.a[v])
    if !ptx_has_phis(m, yes) && yes != next {
        ptx_bra_if(p, cond, false, 66, yes)
        ptx_go(p, m, b, no, next)
    } else if !ptx_has_phis(m, no) {
        ptx_bra_if(p, cond, true, 66, no)
        ptx_go(p, m, b, yes, next)
    } else {
        let k = p.labels
        p.labels += 1
        ptx_bra_if(p, cond, false, 69, k)
        ptx_go(p, m, b, no, 0 - 1)
        ptx_place_label(p.o, 69, k)
        ptx_go(p, m, b, yes, next)
    }
}

// Where a switch jumps to for block `to`: the block itself, or a place that brings the values for its phis
fn ptx_switch_label(mut p: Ptx, m: Ir, to: int) {
    if !ptx_has_phis(m, to) {
        ptx_label(p.o, 66, to)
        return
    }
    if p.e.seen.d[to] == 0 {
        ints_push(p.e.to, to)
        ints_push(p.e.label, p.labels)
        p.labels += 1
        p.e.seen.d[to] = p.labels
    }
    ptx_label(p.o, 69, p.e.seen.d[to] - 1)
}

fn ptx_switch(mut p: Ptx, m: Ir, b: int, v: int) {
    let n = m.ins.x[v]
    let at = m.ins.b[v]
    p.e.to.n = 0
    p.e.label.n = 0
    p.a = m.ins.a[v]
    p.w = ptx_width(m.ins.ty[p.a])
    mut low = 0
    mut high = 0
    mut i = 0
    while i < n {
        let number = m.pool.d[at + 2 * i]
        low = if i == 0 { number } else { min2(low, number) }
        high = if i == 0 { number } else { max2(high, number) }
        i += 1
    }
    // The difference of two numbers of 64 bits can wrap, then it is negative
    let span = high - low
    if n >= 5 && span > 0 && span < 512 && span < 4 * n {
        ptx_jump_table(p, m, v, low, span)
    } else {
        i = 0
        while i < n {
            p.x = m.pool.d[at + 2 * i]
            px(p, m, v, "setp.eq.$t $p0, $A, $x")
            put_str(p.o, "	@")
            ptx_reg(p.o, RC_P(), px_pred(p))
            put_str(p.o, " bra ")
            ptx_switch_label(p, m, m.pool.d[at + 2 * i + 1])
            ptx_end(p.o)
            i += 1
        }
    }
    put_str(p.o, "	bra ")
    ptx_switch_label(p, m, m.ins.c[v])
    ptx_end(p.o)
    i = 0
    while i < p.e.to.n {
        ptx_place_label(p.o, 69, p.e.label.d[i])
        p.e.seen.d[p.e.to.d[i]] = 0
        ptx_go(p, m, b, p.e.to.d[i], 0 - 1)
        i += 1
    }
}

fn ptx_jump_table(mut p: Ptx, m: Ir, v: int, low: int, span: int) {
    let n = m.ins.x[v]
    let at = m.ins.b[v]
    p.x = low
    p.y = span
    px(p, m, v, if p.w == 32 { "sub.s32 $r0, $A, $x;setp.gt.u32 $p0, $r0, $y" } else { "sub.s64 $q0, $A, $x;setp.gt.u64 $p0, $q0, $y;cvt.u32.u64 $r0, $q0" })
    let index = p.regs[RC_R()] - 1
    put_str(p.o, "	@")
    ptx_reg(p.o, RC_P(), px_pred(p))
    put_str(p.o, " bra ")
    ptx_switch_label(p, m, m.ins.c[v])
    ptx_end(p.o)
    // Holes of the table lead to the default block
    let table = p.labels
    p.labels += 1
    mut to = ints_new(span + 1)
    ints_fill(to, span + 1, m.ins.c[v])
    mut i = n - 1
    while i >= 0 {
        to.d[m.pool.d[at + 2 * i] - low] = m.pool.d[at + 2 * i + 1]
        i -= 1
    }
    ptx_label(p.o, 74, table)
    put_str(p.o, ": .branchtargets ")
    i = 0
    while i <= span {
        if i > 0 { put_str(p.o, ", ") }
        ptx_switch_label(p, m, to.d[i])
        i += 1
    }
    ptx_end(p.o)
    put_str(p.o, "	brx.idx ")
    ptx_reg(p.o, RC_R(), index)
    put_str(p.o, ", ")
    ptx_label(p.o, 74, table)
    ptx_end(p.o)
}

// ---- mcopy and mfill --------------------------------------------------------------------------------------------------------
// One loop over words of four bytes when both addresses and the length allow it, one over bytes. An area that overlaps
// its source from above is copied from its end: $q8 is the step, positive or negative
fn pt_mcopy() -> str {
    return "setp.le.s64 $p0, $C, 0;@$p0 bra $L2;sub.s64 $q0, $A, $B;setp.lt.u64 $p1, $q0, $C;or.b64 $q1, $A, $B;or.b64 $q2, $q1, $C;and.b64 $q3, $q2, 3;setp.eq.b64 $p2, $q3, 0;selp.b64 $q4, 4, 1, $p2;sub.s64 $q5, $C, $q4;selp.b64 $q6, $q5, 0, $p1;neg.s64 $q7, $q4;selp.b64 $q8, $q7, $q4, $p1;add.s64 $q0, $A, $q6;add.s64 $q1, $B, $q6;mov.b64 $q9, $C;@!$p2 bra $L1;$L0: ld.$nb32 $r0, [$q1];st.$Nb32 [$q0], $r0;add.s64 $q0, $q0, $q8;add.s64 $q1, $q1, $q8;sub.s64 $q9, $q9, 4;setp.gt.s64 $p3, $q9, 0;@$p3 bra $L0;bra $L2;$L1: ld.$nu8 $r0, [$q1];st.$Nb8 [$q0], $r0;add.s64 $q0, $q0, $q8;add.s64 $q1, $q1, $q8;sub.s64 $q9, $q9, 1;setp.gt.s64 $p3, $q9, 0;@$p3 bra $L1"
}

fn pt_mfill() -> str {
    return "setp.le.s64 $p0, $C, 0;@$p0 bra $L2;cvt.u32.u64 $r0, $B;and.b32 $r1, $r0, 255;mul.lo.s32 $r2, $r1, 16843009;or.b64 $q0, $A, $C;and.b64 $q1, $q0, 3;setp.ne.b64 $p1, $q1, 0;mov.b64 $q2, $A;mov.b64 $q3, $C;@$p1 bra $L1;$L0: st.$Nb32 [$q2], $r2;add.s64 $q2, $q2, 4;sub.s64 $q3, $q3, 4;setp.gt.s64 $p2, $q3, 0;@$p2 bra $L0;bra $L2;$L1: st.$Nb8 [$q2], $r2;add.s64 $q2, $q2, 1;sub.s64 $q3, $q3, 1;setp.gt.s64 $p2, $q3, 0;@$p2 bra $L1"
}

fn ptx_block_move(mut p: Ptx, m: Ir, v: int) {
    p.a = m.ins.a[v]
    p.b = m.ins.b[v]
    p.c = m.ins.c[v]
    p.at.space = p.space.d[p.a]
    if m.ins.op[v] == O_MFILL() {
        px(p, m, v, pt_mfill())
    } else {
        p.y = p.space.d[p.b]
        px(p, m, v, pt_mcopy())
    }
    // The end of the pattern needs an instruction behind its label
    ptx_place_label(p.o, 76, p.labels - 1)
}
