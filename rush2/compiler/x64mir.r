// Machine code of one function for x86-64 while it is being made. The parts that do not depend on the machine
// (blocks with their frequencies, virtual registers, constants, lists of moves, atoms, pieces) are the ones of the
// ARM64 generator: a64mir.r, a64live.r, a64ra.r.
//
// An operand is a number: 0..15 = general registers, 32..47 = vector registers, 64 and up = virtual registers,
// -1 = none. In lists of moves a number below -1 is a constant: -2 - row in Consts.
//
// An instruction has up to five registers: the result d, the operands n and m, a third one a, and i, the index of an
// address. m is what the machine calls r/m: a register or, with XR_MEM, the base of an address in memory. Most
// integer instructions overwrite their first operand. Here they still have three operands: XR_TIE tells that n has to
// be moved to d first, which costs nothing when both get the same register.

// ---- kinds ------------------------------------------------------------------------------------
fn XK_OP() -> int { return 0 }          // one instruction: word w, see x64enc.r
fn XK_COPY() -> int { return 1 }        // d = n, nothing if both get the same register
fn XK_INT() -> int { return 2 }         // d = integer x; y = 1 for 64 bits
fn XK_FLT() -> int { return 3 }         // d = float with the bits x; y = 0 single, 1 double, 2 all 128 bits zero, 3 literal x
fn XK_ADDR() -> int { return 4 }        // d = address of the name x
fn XK_SLOT() -> int { return 5 }        // d = address of slot x + y bytes
fn XK_ARG() -> int { return 6 }         // d = argument on the stack of the caller, x = offset, y = type
fn XK_ADDI() -> int { return 7 }        // d = n + x; y = 1 for 64 bits. Leaves the flags alone where they are needed
fn XK_LEA() -> int { return 8 }         // d = the address in m, i, k, x; y = 1 for 64 bits; the flags as above
fn XK_CALL() -> int { return 9 }        // q = row in Calls, n = address if it is not known by name
fn XK_DEFS() -> int { return 10 }       // values out of fixed registers: x = first move, y = number
fn XK_RET() -> int { return 11 }        // x = first move, y = number
fn XK_BR() -> int { return 12 }         // w, unless it is 0, sets the flags; goes to the first successor on condition c
fn XK_JMP() -> int { return 13 }
fn XK_SWITCH() -> int { return 14 }     // n = number, q = the switch; d and a are used on the way
fn XK_CHK() -> int { return 15 }        // w as above, leaves for a trap on condition c; q = row in Checks
fn XK_TRAP() -> int { return 16 }       // q = row in Checks
fn XK_DEAD() -> int { return 17 }       // never reached
fn XK_FIX() -> int { return 18 }        // an instruction with operands in fixed registers: q = row in Calls, c = XF_*
fn XK_BRX() -> int { return 19 }        // w as above, leaves the block early on condition c for successor q
fn XK_SHI() -> int { return 20 }        // d = n shifted by y; q = XS_* + (64 bits << 3)
fn XK_CMOV() -> int { return 21 }       // d = m on condition c, otherwise n; y = 1 for 64 bits
fn XK_SET() -> int { return 22 }        // d = 1 on condition c, otherwise 0
fn XK_BSWAP() -> int { return 23 }      // d = n with the bytes the other way round; y = 1 for 64 bits
fn XK_FMA() -> int { return 24 }        // d = n * m + a in the way q tells: op + 4 * double + 8 * all lanes + 16 * ymm
fn XK_COLD() -> int { return 25 }       // conversions with a rare case behind the code, q = XZ_*
fn XK_LOOP() -> int { return 26 }       // atomic operation that is tried until nobody came between; q = XA_* + 8 * 64 bits

// XK_FIX: which instruction
fn XF_PLAIN() -> int { return 0 }       // the word w with m
fn XF_SDIV() -> int { return 1 }        // + 8 for 64 bits; the divisor may be 0 or -1
fn XF_UDIV() -> int { return 2 }
fn XF_SURE() -> int { return 4 }        // added: the divisor is known to be none of those

// ---- what an instruction does with its fields --------------------------------------------------
fn XR_D() -> int { return 1 }           // d is written
fn XR_N() -> int { return 2 }           // n is read
fn XR_M() -> int { return 4 }           // m is read
fn XR_A() -> int { return 8 }           // a is read
fn XR_AW() -> int { return 16 }         // a is written as well
fn XR_MEM() -> int { return 32 }        // r/m is memory: base m, index i, form k, offset x, name r
fn XR_TIE() -> int { return 64 }        // d takes the place of n
fn XR_SWAP() -> int { return 128 }      // n and m may be exchanged
fn XR_FSET() -> int { return 256 }      // changes the flags
fn XR_FUSE() -> int { return 512 }      // reads the flags
fn XR_LATE() -> int { return 1024 }     // m, or the address, is still needed when d has been written
fn XR_MOK() -> int { return 2048 }      // m can be read from its place in the frame
fn XR_IMM() -> int { return 4096 }      // the number y stands behind the instruction
fn XR_RMD() -> int { return 8192 }      // r/m is d itself
fn XR_LOCK() -> int { return 16384 }
fn XR_NLATE() -> int { return 32768 }   // n is still needed when d has been written
fn XKIND() -> int { return 16 }         // the kind stands from this bit on
fn XFLOATS() -> int { return 1 << 24 }  // hangs above another instruction, see Xi.up

fn XR_DN() -> int { return 3 }
fn XR_DM() -> int { return 5 }
fn XR_DNM() -> int { return 7 }

// Where an address stands: k = scale + (space << 4)
fn AS_REG() -> int { return 0 }
fn AS_SLOT() -> int { return 1 }        // r = slot of the program
fn AS_NAME() -> int { return 2 }        // r = name that this module defines
fn AS_LIT() -> int { return 3 }         // r = row in the list of literals
fn AS_ARG() -> int { return 4 }         // the area where the caller has put arguments

struct Xi {
    w: i64_buf,
    f: i64_buf,                         // roles + (kind << 16)
    d: i64_buf, n: i64_buf, m: i64_buf, a: i64_buf, i: i64_buf,
    k: i64_buf, x: i64_buf, r: i64_buf, // the address
    y: i64_buf,                         // the number
    c: i64_buf, q: i64_buf,             // condition XC_*, and what the kind needs besides
    v: i64_buf,                         // the value of the RIR it was made for
    up: i64_buf,                        // first of the constants (+ 1) that stand directly above, more of them linked by nx
    nx: i64_buf,
    cnt: int
}

fn xi_new(n: int) -> Xi {
    return Xi { w: i64_buf(n), f: i64_buf(n), d: i64_buf(n), n: i64_buf(n), m: i64_buf(n), a: i64_buf(n), i: i64_buf(n), k: i64_buf(n), x: i64_buf(n), r: i64_buf(n), y: i64_buf(n), c: i64_buf(n), q: i64_buf(n), v: i64_buf(n), up: i64_buf(n), nx: i64_buf(n), cnt: 0 }
}

fn xi_room(mut s: Xi) {
    let n = len(s.w) * 2
    s.w = wider(s.w, n)
    s.f = wider(s.f, n)
    s.d = wider(s.d, n)
    s.n = wider(s.n, n)
    s.m = wider(s.m, n)
    s.a = wider(s.a, n)
    s.i = wider(s.i, n)
    s.k = wider(s.k, n)
    s.x = wider(s.x, n)
    s.r = wider(s.r, n)
    s.y = wider(s.y, n)
    s.c = wider(s.c, n)
    s.q = wider(s.q, n)
    s.v = wider(s.v, n)
    s.up = wider(s.up, n)
    s.nx = wider(s.nx, n)
}

fn xi_add(mut s: Xi, w: int, f: int, d: int, n: int, m: int, a: int, v: int) -> int {
    if s.cnt == len(s.w) { xi_room(s) }
    let e = s.cnt
    s.w[e] = w
    s.f[e] = f
    s.d[e] = d
    s.n[e] = n
    s.m[e] = m
    s.a[e] = a
    s.i[e] = 0 - 1
    s.k[e] = 0
    s.x[e] = 0
    s.r[e] = 0
    s.y[e] = 0
    s.c[e] = 0
    s.q[e] = 0
    s.v[e] = v
    s.up[e] = 0
    s.nx[e] = 0
    s.cnt = e + 1
    return e
}

fn xi_kind(f: int) -> int { return (f >> 16) & 255 }

// An address: base + (index << scale) + off, both registers or -1, or something else instead of the base
struct XAt { space: int, base: int, index: int, scale: int, off: int, ref: int }

// The operand r/m of the next instruction: a register, or memory when mem = 1, then c.at tells where
struct XArg { mem: int, reg: int }

// A comparison ready for the machine: a against b (or against the number imm when konst = 1), flags give cc.
// orig: the number before it was adjusted; flip = 1: the sides were exchanged; via: value + 1 of an operation that
// sets the same flags; size: bytes that are compared, 1 when both are known to be small
struct XCmp { a: int, b: int, sf: int, cc: int, konst: int, imm: int, orig: int, fp: int, flip: int, via: int }

// The pairs that become operations on 256 bits, see x64pair.r
struct XPair {
    def: Ints,                          // by virtual register: instruction + 1 that writes it, or -1 - row of a phi
    defb: Ints,                         // its block
    use: Ints,                          // first row of its uses + 1
    who: Ints, unx: Ints,               // by use: instruction, or -1 - row in c.h.arg; next
    blk: Ints,                          // by instruction: block
    mate: Ints,                         // by instruction, then by phi: the other half + 1
    up: Ints,                           // 1 = the upper half
    top: Ints,                          // by phi: its block
    argp: Ints, argb: Ints,             // by row of c.h.arg: phi, block it comes from
    upper: Ints, lower: Ints,           // by virtual register: the one with the other half + 1
    work: Ints,
    group: Ints, net: Ints,             // by pair: the pairs it hangs together with; what they save
    whole: Ints,                        // by virtual register of a lower half: the ymm register
    twice: Ints,                        // by virtual register: ymm register with it in both halves + 1
    first: Ints, last: Ints, next: Ints // by instruction: new ones in front of it
}

struct XSel {
    fun: int, cur: int, val: int,
    home: int,                          // cheapest block for constants used in cur
    lo: int, term: int,                 // first instruction of cur, the highest one that belongs to its end
    calls: int,
    nm_trap: int, nm_move: int, nm_set: int,
    last: int,                          // comparison in c.p whose flags are still there, + 1
    qc: int,                            // the register with the sticky flag of saturating operations, 0 = none yet
    wide: int,                          // 1 = the function uses ymm registers
    clob: Ints,                         // by function: registers a call of it changes, 0 = not known yet
    here: Ints,                         // by name: 1 = defined in this module
    y: XPair
}

struct X64 {
    s: Xi,                              // while selecting: every block last instruction first
    p: Xi,                              // in the order of the program
    sp: Spans,
    t: Vregs, k: MirConsts, l: Moves, c: Calls, q: Checks, z: Slots, b: Mb, h: Phis, v: MirVals,
    g: Cfg,
    at: XAt, ar: XArg, cm: XCmp, mg: Magic,
    lit: Ints,                          // literals of the function: low and high eight bytes, size, label
    work: Ints,                         // worklist
    sink: Ints,                         // steps of loop counters that are placed late: (value, instruction above which)
    near: Ints, ploc: Ints,
    chain: Ints,                        // by block: highest instruction + 1 of an end with several branches
    hold: Ints,                         // by atom: where its register is needed although nothing reads it there
    sel: XSel, frame: XFrame, ra: Ra, out: XOut,
    lv: Live, bo: Bounds, pa: Par, lay: Lay
}

// Kinds of virtual registers: 0 = general, 1 = float, 2 = vector of 16 bytes, 3 = of 32 bytes (x64pair.r). The type of a move that
// keeps everything such a register holds; TY_WIDE exists only here
fn TY_WIDE() -> int { return 99 }
fn xkind_type(kind: int) -> int { return if kind == 3 { TY_WIDE() } else { kind_type(kind) } }

fn xk_of(kind: int) -> int { return kind << 16 }

// ---- blocks: as in a64mir.r, for this structure ----------------------------------------------------
fn xb_parent(c: X64, h: int) -> int {
    let d = c.b.depth.d[h] - 1
    if d == 0 { return 0 - 1 }
    mut p = c.g.idom.d[h]
    while c.b.depth.d[p] > d { p = c.g.idom.d[c.b.head.d[p]] }
    return c.b.head.d[p]
}

fn xb_succs(mut c: X64, m: Ir, i: int) {
    let r = c.b.rir.d[i]
    let at = c.b.succ.n
    c.b.sat.d[i] = at
    let n = n_succ(m, r)
    mut j = 0
    while j < n {
        let s = c.g.num.d[succ_at(m, r, j)]
        mut seen = false
        mut k = at
        while k < c.b.succ.n && !seen {
            seen = c.b.succ.d[k] == s
            k += 1
        }
        if !seen { ints_push(c.b.succ, s) }
        j += 1
    }
    c.b.sn.d[i] = c.b.succ.n - at
}

fn xb_before(c: X64, h: int) -> int {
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

fn xb_build(mut c: X64, m: Ir, f: int) {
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
        if c.b.head.d[i] == i { c.b.parent.d[i] = xb_parent(c, i) }
        xb_succs(c, m, i)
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
        if c.b.head.d[i] == i { c.b.before.d[i] = xb_before(c, i) }
        i += 1
    }
}
