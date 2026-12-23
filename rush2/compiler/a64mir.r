// Machine code of one function while it is being made: instructions with virtual
// registers, blocks, constants, lists of moves. Everything here is used again for
// the next function, so arrays grow to the largest function and stay.
//
// An operand is a number: 0..31 = x registers (31 is zero or sp), 32..63 = v
// registers, 64 and up = virtual registers, -1 = none. In lists of moves a
// number below -1 is a constant: -2 - row in Consts.

fn NONE() -> int { return 0 - 1 }
fn XZ() -> int { return 31 }
fn VIRT() -> int { return 64 }

// In the field for the kind: the instruction hangs above another one, see Mi.up
fn FLOATS() -> int { return 1 << 20 }

// ---- kinds of machine instructions ---------------------------------------------------
fn MK_OP() -> int { return 0 }          // one word with registers in its fields
fn MK_COPY() -> int { return 1 }        // d = n, nothing if both get the same register
fn MK_INT() -> int { return 2 }         // d = integer x; y = 1 for 64 bits
fn MK_FLT() -> int { return 3 }         // d = float with the bits x; y = 0 single, 1 double
fn MK_ADDR() -> int { return 4 }        // d = address of the name x
fn MK_SLOT() -> int { return 5 }        // d = address of slot x + y bytes
fn MK_ARG() -> int { return 6 }         // d = argument on the stack of the caller, x = offset, y = type
fn MK_OFFS() -> int { return 7 }        // d = n + x, for addresses moved out of loops
fn MK_MEMS() -> int { return 8 }        // load or store at slot x + y bytes
fn MK_CALL() -> int { return 9 }        // x = row in Calls, n = address if it is not known by name
fn MK_DEFS() -> int { return 10 }       // values out of fixed registers: x = first move, y = number
fn MK_RET() -> int { return 11 }        // x = first move, y = number
fn MK_BR() -> int { return 12 }         // w sets the flags or tests and branches itself, x = condition, y = 1: w is cbz or tbz
fn MK_JMP() -> int { return 13 }
fn MK_SWITCH() -> int { return 14 }     // n = number, x = the switch
fn MK_CHK() -> int { return 15 }        // like MK_BR, leaves for a trap; a = row in Checks
fn MK_TRAP() -> int { return 16 }       // x = row in Checks
fn MK_DEAD() -> int { return 17 }       // never reached
fn MK_CHKQC() -> int { return 18 }      // x = row in Checks
fn MK_LOADN() -> int { return 19 }      // w reads from address n into neighbouring registers, then they go where moves x .. x + y - 1 say
fn MK_STOREN() -> int { return 20 }     // the moves bring values into neighbouring registers, then w writes them to address n
fn MK_TBLN() -> int { return 21 }       // the moves bring table registers into neighbouring registers, then w looks up m into d

// ---- what an instruction does with its register fields ----------------------------------
fn RO_D() -> int { return 1 }           // d is written
fn RO_DR() -> int { return 2 }          // d is read as well, or only read
fn RO_N() -> int { return 4 }
fn RO_NW() -> int { return 8 }          // n is written: address with an update
fn RO_M() -> int { return 16 }
fn RO_A() -> int { return 32 }
fn RO_AW() -> int { return 64 }
fn RO_FSET() -> int { return 256 }      // changes the flags
fn RO_FUSE() -> int { return 512 }      // reads the flags
fn RO_MW() -> int { return 1024 }       // m is written as well
fn KIND_SHIFT() -> int { return 12 }

fn RO_DN() -> int { return 5 }
fn RO_DM() -> int { return 17 }
fn RO_DNM() -> int { return 21 }
fn RO_DNMA() -> int { return 53 }

struct Mi {
    w: i64_buf,                         // word with empty register fields
    f: i64_buf,                         // roles + (kind << 12)
    d: i64_buf, n: i64_buf, m: i64_buf, a: i64_buf,
    x: i64_buf, y: i64_buf,
    v: i64_buf,                         // the value of the RIR it was made for
    up: i64_buf,                        // first of the constants (+ 1) that stand directly above; more of them linked by a
    cnt: int
}

fn mi_new(n: int) -> Mi {
    return Mi { w: i64_buf(n), f: i64_buf(n), d: i64_buf(n), n: i64_buf(n), m: i64_buf(n), a: i64_buf(n), x: i64_buf(n), y: i64_buf(n), v: i64_buf(n), up: i64_buf(n), cnt: 0 }
}

fn mi_room(mut s: Mi) {
    let n = len(s.w) * 2
    s.w = wider(s.w, n)
    s.f = wider(s.f, n)
    s.d = wider(s.d, n)
    s.n = wider(s.n, n)
    s.m = wider(s.m, n)
    s.a = wider(s.a, n)
    s.x = wider(s.x, n)
    s.y = wider(s.y, n)
    s.v = wider(s.v, n)
    s.up = wider(s.up, n)
}

fn mi_add(mut s: Mi, w: int, f: int, d: int, n: int, m: int, a: int, v: int) -> int {
    if s.cnt == len(s.w) { mi_room(s) }
    let i = s.cnt
    s.w[i] = w
    s.f[i] = f
    s.d[i] = d
    s.n[i] = n
    s.m[i] = m
    s.a[i] = a
    s.x[i] = 0
    s.y[i] = 0
    s.v[i] = v
    s.up[i] = 0
    s.cnt = i + 1
    return i
}

// ---- virtual registers: 0 = x register, 1 = float, 2 = all 128 bits of a v register -----------
// own: row + 1 of the constant it holds, -1 - row in the sink list, 0 = neither
struct Vregs { kind: Ints, own: Ints }

fn vreg_new(mut t: Vregs, kind: int) -> int {
    ints_push(t.own, 0)
    return VIRT() + ints_push(t.kind, kind)
}
fn kind_of_type(ty: int) -> int {
    if ty <= T_I64() { return 0 }
    if ty == T_V() { return 2 }
    return 1
}

// ---- constants: everything that can be made anywhere without reading a register --------------
fn KC_INT() -> int { return 0 }         // val, aux = 1 for 64 bits
fn KC_FLT() -> int { return 1 }         // val = bits, aux = 1 for double
fn KC_ADDR() -> int { return 2 }        // val = name
fn KC_SLOT() -> int { return 3 }        // val = slot, aux = bytes
fn KC_ARG() -> int { return 4 }         // val = offset in the area of the caller, aux = type
fn KC_UNDEF() -> int { return 5 }
fn KC_OFFS() -> int { return 6 }        // val = virtual register, aux = bytes added to it
fn KC_SUM() -> int { return 7 }         // val = virtual register, aux = another one + (shift << 32), added

struct MirConsts {
    kind: Ints, val: Ints, aux: Ints,
    home: Ints,                         // block that holds the definition, -1 = closed
    vreg: Ints,
    top: Ints,                          // the definition goes above this instruction
    next: Ints,                         // chain of the hash table
    bnext: Ints,                        // chain of the constants of one block
    head: i64_buf,                      // hash table: row + 1
    bhead: Ints                         // by block: row + 1
}

fn mir_consts_new() -> MirConsts {
    return MirConsts { kind: ints_new(64), val: ints_new(64), aux: ints_new(64), home: ints_new(64), vreg: ints_new(64), top: ints_new(64), next: ints_new(64), bnext: ints_new(64), head: i64_buf(256), bhead: ints_new(64) }
}

fn const_add(mut k: MirConsts, kind: int, val: int, aux: int) -> int {
    ints_push(k.val, val)
    ints_push(k.aux, aux)
    ints_push(k.home, 0 - 1)
    ints_push(k.vreg, 0)
    ints_push(k.top, 0 - 1)
    ints_push(k.next, 0)
    ints_push(k.bnext, 0)
    return ints_push(k.kind, kind)
}

// ---- lists of moves that happen at once: arguments, results, values of phis ---------------------
// dst: register, or -2 - offset for an argument on the stack. ty: type of the value
struct Moves { dst: Ints, src: Ints, ty: Ints }

fn move_add(mut l: Moves, dst: int, src: int, ty: int) -> int {
    ints_push(l.src, src)
    ints_push(l.ty, ty)
    return ints_push(l.dst, dst)
}

// clob: registers the call changes, a bit for x0..x30 and v0..v31 (from bit 32)
struct Calls { list: Ints, count: Ints, clob: Ints, name: Ints, area: Ints }

// A check: where the operands stand when it fails. side = 0 none, 1 field n, 2 field m, 3 the number in val;
// 4 field d; form = L_X, L_W, L_D, L_S. undo = how an operand whose register the result took comes back: 1 after an
// addition, 2 after a subtraction; 3 = the operands of the multiplication in front, as far as they are still there
struct Checks { site: Ints, lside: Ints, lform: Ints, lval: Ints, rside: Ints, rform: Ints, rval: Ints, undo: Ints }

// Spans: stretches of at most 15 instructions inside a block, the units of register allocation.
// full: 1 = the next instruction opens a new one, 2 = only after one more
struct Spans { at: Ints, n: Ints, block: Ints, cnt: int, full: int }

// The comparison whose flags are valid (on = 1) while the program order is made
struct Flags { on: int, w: int, n: int, m: int }

// Areas of the frame asked for by the program
struct Slots { size: Ints, align: Ints, off: Ints }

// ---- blocks ----------------------------------------------------------------------------------------
// Rows 0.. are the reachable blocks of the RIR in reverse postorder; behind them stand the
// blocks of critical edges, which hold moves only
struct Mb {
    rir: Ints,                          // block of the RIR, -1 for an edge
    sat: Ints, sn: Ints, succ: Ints,    // successors without repetition
    weight: Ints,                       // next to succ: chance of going there, compared with its neighbours
    pat: Ints, pn: Ints, pred: Ints,
    freq: Ints,
    depth: Ints, head: Ints,            // loops around it, header of the innermost one or -1
    cold: Ints,
    self: Ints,                         // 1 = leads to a call of the function itself, whatever happens
    parent: Ints,                       // by header: header of the loop around that loop
    before: Ints,                       // by header: the block in front of the loop
    lo: Ints, hi: Ints,                 // its instructions while selecting, last one first
    sp: Ints, spn: Ints,                // its spans
    phat: Ints, phn: Ints,              // its phis
    n: int, nrir: int
}
fn mb_new() -> Mb {
    return Mb { rir: ints_new(64), sat: ints_new(64), sn: ints_new(64), succ: ints_new(64), weight: ints_new(64), pat: ints_new(64), pn: ints_new(64), pred: ints_new(64), freq: ints_new(64), depth: ints_new(64), head: ints_new(64), cold: ints_new(64), self: ints_new(64), parent: ints_new(64), before: ints_new(64), lo: ints_new(64), hi: ints_new(64), sp: ints_new(64), spn: ints_new(64), phat: ints_new(64), phn: ints_new(64), n: 0, nrir: 0 }
}

// Phis: v = value of the RIR, reg = virtual register; the argument for predecessor j stands at arg + j
struct Phis { v: Ints, reg: Ints, at: Ints, arg: Ints }

// ---- facts about the values of the RIR while selecting -----------------------------------------------
struct MirVals {
    vr: i64_buf,                        // virtual register, 0 = not asked for
    uses: i64_buf,
    addrs: i64_buf,                     // how many of the uses are parts of addresses
    flat: i64_buf,                      // accesses that use it as their whole address: number * 16 + log2 of their size
    form: i64_buf,                      // of a load: what its only user makes of it, LF_*
    mate: i64_buf,                      // lower one of a pair: the upper one + 1; DONE
    next: i64_buf                       // upper one of a pair: the lower one + 1; of a call and its proj: next proj + 1
}
fn LF_SEXT() -> int { return 1 }        // sign extended to 64 bits
fn LF_OTHER() -> int { return 2 }       // the same bits in the other register file
fn DONE() -> int { return 0 - 1 }       // in mate: its code has been made together with the partner

// The address form chosen by sl_addr: slot >= 0: slot + off; m >= 0: n + (m << size or 0); otherwise n + off
struct Place { slot: int, n: int, m: int, off: int, ext: int, scaled: int }

// Second operand of an instruction after folding: form 0 = plain, 1 = shifted, 2 = extended
struct Fold {
    form: int, val: int, how: int, count: int,
    src: int, lsb: int, width: int, to: int     // a field: ((src >> lsb) & ones of this width) << to
}

// A comparison ready for the machine: a against b (val of a constant when konst = 1), flags give cc
// orig: the constant before it was adjusted; flip = 1: the sides were exchanged; via: value + 1 of the
// addition or subtraction of the same operands that sets the flags as well
struct Cmp { a: int, b: int, sf: int, cc: int, konst: int, imm: int, orig: int, fp: int, flip: int, via: int }

// The instruction that sets the flags or tests a register: word, roles, operands
struct Test { w: int, f: int, d: int, n: int, m: int }

struct Magic { mul: int, shift: int, more: int }

struct A64 {
    s: Mi,                              // while selecting: every block last instruction first
    p: Mi,                              // in the order of the program
    sp: Spans, fl: Flags,
    t: Vregs, k: MirConsts, l: Moves, c: Calls, q: Checks, z: Slots, b: Mb, h: Phis, v: MirVals,
    g: Cfg,
    at: Place, fo: Fold, cm: Cmp, te: Test, mg: Magic,
    tab: i64_buf,                       // words of vector operations
    work: Ints,                         // worklist
    sink: Ints,                         // steps of loop counters that are placed late: (value, instruction above which)
    near: Ints,                         // memory operations and divisions of the block that may still get a partner
    ploc: Ints,                         // by parameter: register, or -2 - offset in the area of the caller
    sel: Sel, frame: Frame, ra: Ra, out: Out,
    lv: Live, bo: Bounds, pa: Par, lay: Lay
}

// Where selection stands. home = cheapest block for constants used in cur; lo = first
// instruction of cur, term = the highest one that belongs to its end. By function: clob =
// registers a call of it changes, 0 = not known yet; by name: here = 1 when this module defines it.
// check = place of the last check in the block while pairs are looked for. linux: nothing stands below sp, because handlers of
// signals write there, and arguments of C as the standard of ARM has them
struct Sel { fun: int, cur: int, val: int, home: int, lo: int, term: int, check: int, calls: int, nm_trap: int, nm_move: int, nm_set: int, clob: Ints, here: Ints, linux: bool }

// ---- loops and frequencies ----------------------------------------------------------------------------
fn ONE_RUN() -> int { return 1048576 }  // frequency of the entry

// Header of the loop around the loop with header h; loops are properly nested
fn mb_parent(c: A64, h: int) -> int {
    let d = c.b.depth.d[h] - 1
    if d == 0 { return 0 - 1 }
    mut p = c.g.idom.d[h]
    while c.b.depth.d[p] > d { p = c.g.idom.d[c.b.head.d[p]] }
    return c.b.head.d[p]
}

fn mb_in_loop(b: Mb, s: int, h: int) -> bool {
    mut x = b.head.d[s]
    while x >= 0 && b.depth.d[x] > b.depth.d[h] { x = b.parent.d[x] }
    return x == h
}

// Cold: ends in a trap, calls something cold or leads only to cold blocks
fn mb_cold(m: Ir, b: Mb, i: int) -> bool {
    let r = b.rir.d[i]
    let t = m.blk.last[r]
    let op = m.ins.op[t]
    if op == O_TRAP() || op == O_UNREACH() || (m.blk.facts[r] & LF_RARE()) != 0 { return true }
    mut v = m.blk.first[r]
    while v >= 0 {
        let o = m.ins.op[v]
        if o == O_CALL() || o == O_CALLP() || o == O_CALLX() {
            if (m.ins.k[v] & (A_COLD() + A_NORET())) != 0 { return true }
            if o == O_CALL() {
                if (m.fun.attr[fun_find(m, m.ins.x[v])] & (A_COLD() + A_NORET())) != 0 { return true }
            }
        }
        v = m.ins.nx[v]
    }
    let n = b.sn.d[i]
    if n == 0 { return false }
    mut j = 0
    while j < n {
        if b.cold.d[b.succ.d[b.sat.d[i] + j]] == 0 { return false }
        j += 1
    }
    return true
}

// Does the way to block s lead into a loop that block i is not in?
fn mb_enters(b: Mb, i: int, s: int) -> bool {
    mut t = s
    if b.head.d[t] != t && b.sn.d[t] == 1 { t = b.succ.d[b.sat.d[t]] }
    return b.head.d[t] == t && !mb_in_loop(b, i, t)
}

// How much more often than not a comparison holds, in sixteenths: numbers are rarely
// equal, rarely negative, and counts are rarely zero
fn mb_guess(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if op != O_ICMP() && op != O_FCMP() { return 8 }
    let cond = m.ins.k[v] & 255
    if op == O_FCMP() { return if cond == C_EQ() { 6 } else if cond == C_NE() { 10 } else { 8 } }
    let y = m.ins.b[v]
    if m.ins.op[y] != O_CONST() || m.ins.x[y] != 0 { return if cond == C_EQ() { 6 } else if cond == C_NE() { 10 } else { 8 } }
    if cond == C_EQ() || cond == C_LT() || cond == C_LE() { return 6 }
    if cond == C_NE() || cond == C_GT() || cond == C_GE() { return 10 }
    return 8
}

// Chances of the ways out of block i as weights: what is cold almost never happens, a loop
// goes round eight times, a test in front of a loop lets the loop run
fn mb_weights(mut b: Mb, m: Ir, i: int) {
    let at = b.sat.d[i]
    let n = b.sn.d[i]
    let h = b.head.d[i]
    let t = m.blk.last[b.rir.d[i]]
    mut j = 0
    while j < n {
        let s = b.succ.d[at + j]
        mut w = 1024
        if m.ins.op[t] == O_BR() && n == 2 {
            let yes = mb_guess(m, m.ins.a[t])
            w = 128 * (if j == 0 { yes } else { 16 - yes })
        }
        if mb_enters(b, i, s) { w = w * 4 }
        if h >= 0 && !mb_in_loop(b, s, h) { w = 128 }
        if b.cold.d[s] != 0 { w = 1 }
        b.weight.d[at + j] = w
        j += 1
    }
}

// Frequencies in one pass over the reverse postorder: what flows in along forward edges,
// eight times as much for the header of a loop
fn mb_freqs(mut b: Mb) {
    ints_fill(b.freq, b.n, 0)
    mut i = 0
    while i < b.n {
        mut f = b.freq.d[i]
        if i == 0 { f = ONE_RUN() }
        if b.head.d[i] == i && f < (1 << 44) { f = f * 8 }
        if f < 1 { f = 1 }
        b.freq.d[i] = f
        let at = b.sat.d[i]
        let n = b.sn.d[i]
        mut total = 0
        mut j = 0
        while j < n {
            total += b.weight.d[at + j]
            j += 1
        }
        j = 0
        while j < n {
            let s = b.succ.d[at + j]
            let w = b.weight.d[at + j]
            if s > i { b.freq.d[s] += f / total * w + f % total * w / total }
            j += 1
        }
        i += 1
    }
}

// ---- building the blocks --------------------------------------------------------------------------------
fn mb_succs(mut c: A64, m: Ir, i: int) {
    let r = c.b.rir.d[i]
    let at = c.b.succ.n
    c.b.sat.d[i] = at
    let n = n_succ(m, r)
    mut j = 0
    while j < n {
        let s = c.g.num.d[succ_at(m, r, j)]
        mut seen = false
        mut k = at
        // A switch names the same block often; its list stays short enough for this search
        while k < c.b.succ.n && !seen {
            seen = c.b.succ.d[k] == s
            k += 1
        }
        if !seen { ints_push(c.b.succ, s) }
        j += 1
    }
    c.b.sn.d[i] = c.b.succ.n - at
}

fn mb_preds(mut b: Mb) {
    ints_fill(b.pn, b.n, 0)
    ints_fill(b.pat, b.n, 0)
    ints_fill(b.pred, b.succ.n, 0)
    mut i = 0
    while i < b.succ.n {
        b.pn.d[b.succ.d[i]] += 1
        i += 1
    }
    mut at = 0
    i = 0
    while i < b.n {
        b.pat.d[i] = at
        at += b.pn.d[i]
        b.pn.d[i] = 0
        i += 1
    }
    i = 0
    while i < b.n {
        mut j = 0
        while j < b.sn.d[i] {
            let s = b.succ.d[b.sat.d[i] + j]
            b.pred.d[b.pat.d[s] + b.pn.d[s]] = i
            b.pn.d[s] += 1
            j += 1
        }
        i += 1
    }
}

// A function that calls itself comes to an end, so on average one run makes less than one such
// call. Where the guesses say otherwise, the ways that lead to a call of itself get less weight
fn mb_recursion(mut b: Mb, m: Ir, f: int) {
    ints_fill(b.self, b.n, 0)
    mut often = 0
    mut i = b.n - 1
    while i >= 0 {
        mut v = m.blk.first[b.rir.d[i]]
        while v >= 0 {
            if m.ins.op[v] == O_CALL() && m.ins.x[v] == m.fun.name[f] {
                often += b.freq.d[i]
                b.self.d[i] = 1
            }
            v = m.ins.nx[v]
        }
        mut j = 0
        mut all = b.sn.d[i] > 0
        while j < b.sn.d[i] {
            if b.self.d[b.succ.d[b.sat.d[i] + j]] == 0 { all = false }
            j += 1
        }
        if all { b.self.d[i] = 1 }
        i -= 1
    }
    if often <= ONE_RUN() { return }
    let less = often / ONE_RUN() + 1
    i = 0
    while i < b.n {
        mut j = 0
        while j < b.sn.d[i] {
            let at = b.sat.d[i] + j
            if b.self.d[i] == 0 && b.self.d[b.succ.d[at]] == 1 { b.weight.d[at] = max2(b.weight.d[at] / less, 1) }
            j += 1
        }
        i += 1
    }
    mb_freqs(b)
}

fn mb_push(mut b: Mb, rir: int, freq: int, depth: int, head: int, cold: int) -> int {
    let e = b.n
    ints_push(b.rir, rir)
    ints_push(b.freq, freq)
    ints_push(b.depth, depth)
    ints_push(b.head, head)
    ints_push(b.cold, cold)
    ints_push(b.parent, 0 - 1)
    ints_push(b.before, 0 - 1)
    ints_push(b.sat, 0)
    ints_push(b.sn, 0)
    ints_push(b.pat, 0)
    ints_push(b.pn, 0)
    b.n = e + 1
    return e
}

// Every edge from a block with several successors to one with several predecessors gets a
// block of its own, where moves for exactly this edge can stand
fn mb_edges(mut b: Mb) {
    let n = b.n
    mut i = 0
    while i < n {
        let ns = b.sn.d[i]
        mut j = 0
        while j < ns && ns > 1 {
            let at = b.sat.d[i] + j
            let s = b.succ.d[at]
            if b.pn.d[s] > 1 {
                mut total = 0
                mut k = 0
                while k < ns {
                    total += b.weight.d[b.sat.d[i] + k]
                    k += 1
                }
                // The edge lies in the innermost loop that holds both ends
                mut h = b.head.d[i]
                while h >= 0 && !mb_in_loop(b, s, h) { h = b.parent.d[h] }
                let f = max2(b.freq.d[i] / total * b.weight.d[at], 1)
                let e = mb_push(b, 0 - 1, f, if h < 0 { 0 } else { b.depth.d[h] }, h, max2(b.cold.d[s], b.cold.d[i]))
                b.sat.d[e] = ints_push(b.succ, s)
                ints_push(b.weight, 1)
                b.sn.d[e] = 1
                b.pat.d[e] = ints_push(b.pred, i)
                b.pn.d[e] = 1
                b.succ.d[at] = e
                k = b.pat.d[s]
                while b.pred.d[k] != i { k += 1 }
                b.pred.d[k] = e
            }
            j += 1
        }
        i += 1
    }
}

// Where work for a whole loop is done once: its only way in, or a block all ways go through
fn mb_before(c: A64, h: int) -> int {
    mut found = 0 - 1
    mut j = 0
    while j < c.b.pn.d[h] {
        let p = c.b.pred.d[c.b.pat.d[h] + j]
        if !mb_in_loop(c.b, p, h) {
            if found >= 0 { return c.g.idom.d[h] }
            found = p
        }
        j += 1
    }
    return found
}

fn mb_build(mut c: A64, m: Ir, f: int) {
    cfg_build(c.g, m, f)
    let n = c.g.order.n
    c.b.n = 0
    c.b.rir.n = 0
    c.b.freq.n = 0
    c.b.depth.n = 0
    c.b.head.n = 0
    c.b.cold.n = 0
    c.b.parent.n = 0
    c.b.before.n = 0
    c.b.sat.n = 0
    c.b.sn.n = 0
    c.b.pat.n = 0
    c.b.pn.n = 0
    c.b.succ.n = 0
    c.b.nrir = n
    mut i = 0
    while i < n {
        let r = c.g.order.d[i]
        let h = c.g.header.d[r]
        mb_push(c.b, r, 0, c.g.depth.d[r], if h < 0 { 0 - 1 } else { c.g.num.d[h] }, 0)
        i += 1
    }
    i = 0
    while i < n {
        if c.b.head.d[i] == i { c.b.parent.d[i] = mb_parent(c, i) }
        mb_succs(c, m, i)
        i += 1
    }
    i = n - 1
    while i >= 0 {
        if mb_cold(m, c.b, i) { c.b.cold.d[i] = 1 }
        i -= 1
    }
    mb_preds(c.b)
    ints_fill(c.b.weight, c.b.succ.n, 0)
    i = 0
    while i < n {
        mb_weights(c.b, m, i)
        i += 1
    }
    mb_freqs(c.b)
    mb_recursion(c.b, m, f)
    mb_edges(c.b)
    i = 0
    while i < n {
        if c.b.head.d[i] == i { c.b.before.d[i] = mb_before(c, i) }
        i += 1
    }
}
