// The solver of the memory trace, first part: one instance becomes a small program of its own ("ops"), in which a call is replaced by what
// its callee does; then which places are alive, which gets are still valid at each op. Contract: docs/flow.md, section 4
//
// Nothing here depends on a decision, so it is done once for each instance; the rules (flowrule.r) work on the lists made here.

// Ops: kind, place (first variable + path * 2^32, later the number of the node), get, flags, event of the trace, scope, block;
// gets that are valid at the op: lists in fl.li, `b` those that brought something to the place, `l` those that took something from it;
// row of the snapshot or -1
struct FlOps { k: Ints, n: Ints, g: Ints, f: Ints, ev: Ints, sc: Ints, b: Ints, bf: Ints, bn: Ints, lf: Ints, ln: Ints, snap: Ints }

// Gets: destination and source (places, later nodes), flags, op, decision point or -1, depth of loops, decision (MH_*),
// 1 = the source is dead afterwards, position in the order of destinations and of sources, and back; position among the FG_EACH gets;
// gets that take from what this one brought: first and number in fl.li; marks of searches; rows of its holders and the version they belong to;
// 1 = waits in the list of gets that are rather copied than allowed to keep memory alive; 1 = marks its source as empty;
// wk, we: reason kind (FC_*) and causing trace event index for the first copy decision on this get
struct FlGets { d: Ints, s: Ints, f: Ints, op: Ints, pt: Ints, dep: Ints, m: Ints, dead: Ints, c: Ints, a: Ints, byc: Ints, bya: Ints, e: Ints, sf: Ints, sn: Ints,
                vis: Ints, vp: Ints, hf: Ints, hn: Ints, hv: Ints, soft: Ints, clr: Ints, wk: Ints, we: Ints }

// Variables: kind, scope, root node or -1, homes of what it owns and of what its views refer to, 1 = both must be the same, 1 = read parameter
// that is taken, 1 = waits in the list of fl_homes, block of the declaration, memory made for it here or in a callee (1 owned, 2 seen), mark of a search
struct FlVars { k: Ints, sc: Ints, root: Ints, o: Ints, v: Ints, eq: Ints, own: Ints, q: Ints, def: Ints, cell: Ints, mark: Ints }

// Nodes: places of one variable in the order of a walk over its tree, so everything at and below a node is the interval [n, end)
struct FlNodes { v: Ints, p: Ints, end: Ints, up: Ints, c0: Ints, a0: Ints, e0: Ints, tk: Ints, tch: Ints, tsib: Ints, tno: Ints, slots: i64_buf, stamp: int, n: int }

// Blocks: first op, number of ops, order. Bit sets, all in `bits`: 4 for each block of lw words: gen, kill, alive at the beginning, alive at the end;
// from word `fb` on 3 for each block of fw words: gen, kill, valid at the beginning; from word `cur` on the set of the walk
// sd: depth of loops by scope; mark: marks of a search over blocks, work: steps of all searches so far
struct FlBlocks { first: Ints, n: Ints, order: Ints, seen: Ints, bits: Ints, sd: Ints, mark: Ints, stamp: int, work: int, lw: int, fw: int, fb: int, cur: int, cw: int, bn: int }

// Rows of the searches of flowrule.r: op, path, 1 = somewhere below, get that led here, row before, further columns
struct FlRows { o: Ints, r: Ints, l: Ints, g: Ints, b: Ints, x: Ints, y: Ints, z: Ints, stamp: int, raw: int, again: int, two: Ints, steps: int }   // raw 1: who holds only a bare address is passed over; again: the get whose source is used again (fl_last)

// Holders of an alias: get, form (1 = value with parts that own memory, 2 = view), path of the place that owns the memory, 1 = somewhere below
// it, row before, path where the holder keeps it, 1 = it has the address of the place itself
struct FlHold { g: Ints, form: Ints, path: Ints, low: Ints, up: Ints, at: Ints, addr: Ints }

struct FlState {
    op: FlOps, gt: FlGets, vr: FlVars, nd: FlNodes, bk: FlBlocks, rw: FlRows, ho: FlHold,
    li: Ints, sn: Ints, need: Ints, chg: Ints,                              // lists of gets, snapshots, ops that need an owner, ops that change something
    mine: Ints, so: Ints, mk: Ints,                                                   // wishes of this instance: pairs of hidden regions; gets that wait (fl_homes); gets that mark
    fa: Ints, ar: Ints, ov: Ints, st: Ints,                                 // facts of a callee, places of its arguments, wishes (pairs of variables), stack
    cl: Ints,                                                               // calls: call, event, variable of the raw result or -1, get of the result or -1, first decision point
    inst: int, vn: int, version: int, coarse: int, off: int, rounds: int, npar: int, closed: int, news: int,
    er: Ints,                                                               // errors: kind, instance, event, event
    cp: Ints,                                                               // copies: kind, instance, get event, cause event, flags
    big: int
}

// ---- constants --------------------------------------------------------------------------------------------------------------------
fn FO_DEF() -> int { return 1 }
fn FO_USE() -> int { return 2 }
fn FO_NEW() -> int { return 3 }
fn FO_GET() -> int { return 4 }
fn FO_WRITE() -> int { return 5 }
fn FO_APPEND() -> int { return 6 }
fn FO_SET() -> int { return 7 }
fn FO_DROP() -> int { return 8 }
fn FO_RET() -> int { return 9 }        // the caller reads this variable: the result or a `mut` parameter

fn FF_LOOSE() -> int { return 1 }      // the op concerns something at or below the place, not known what
fn FF_LATE() -> int { return 2 }       // the op stands for something a callee does: no decision point
fn FF_VIEW() -> int { return 4 }       // what the place had owns no memory: there is nothing to give back
fn FF_KEPT() -> int { return 8 }       // an append in a callee that does not give the old buffer back

// What passes from the source to the destination of a get. O: memory a value owns, V: memory its views refer to
fn TR_OO() -> int { return 1 }
fn TR_VV() -> int { return 2 }
fn TR_OV() -> int { return 4 }
fn TR_VO() -> int { return 8 }
fn FG_ADDR() -> int { return 16 }
fn FG_EACH() -> int { return 32 }
fn FG_OUT() -> int { return 64 }
fn FG_NEED() -> int { return 128 }     // the destination has to own the value
fn FG_WEAK() -> int { return 256 }     // what the destination had before may still be there
fn FG_ONCE() -> int { return 512 }     // from a callee: nothing else refers to it afterwards
fn FG_LD() -> int { return 1024 }      // destination: somewhere below the place
fn FG_LS() -> int { return 2048 }      // source: somewhere below the place
fn FG_FIX() -> int { return 4096 }     // happens inside of a callee: cannot be a copy
fn FG_RES() -> int { return 8192 }
fn FG_FLAT() -> int { return 16384 }
fn FG_PART() -> int { return 32768 }
fn FG_ONLY() -> int { return 65536 }
fn FG_MIX() -> int { return 131072 }   // a resource together with memory
fn FG_RAW() -> int { return 524288 }   // a bare address of the library
fn FG_TAKE() -> int { return 262144 }  // an argument that the callee takes

// Rules that the tests switch off, one at a time, to see that the random programs notice it: bits of f.off. The first two only cost
fn FX_SOFT() -> int { return 1 }           // nothing is copied in order to keep memory short
fn FX_KEEP() -> int { return 2 }           // nothing is given back
fn FX_SAME() -> int { return 4 }           // after a move both sides have one home
fn FX_APPEND() -> int { return 8 }         // an append is a change
fn FX_GROW() -> int { return 16 }          // an append in a callee gives the old buffer back
fn FX_SET() -> int { return 32 }           // an assignment is a change
fn FX_WRITE() -> int { return 64 }         // a write is a change
fn FX_NEED() -> int { return 128 }         // who changes memory has to own it
fn FX_RETURN() -> int { return 256 }       // no value that the caller gets sees memory that another one owns, or itself
fn FX_EACH() -> int { return 1024 }        // a loop that visits a container uses it until its end
fn FX_LOOK() -> int { return 2048 }        // owned memory lives as long as the views of it
fn FX_VIEW() -> int { return 4096 }        // memory that a view brought lives as long as what got the view
fn FX_BOTH() -> int { return 8192 }        // new memory of a callee may be owned or seen
fn FX_OVER() -> int { return 16384 }       // wishes of callees
fn FX_GSEEN() -> int { return 32768 }      // only memory that nobody sees is given back
fn FX_GOWN() -> int { return 65536 }       // only the owner gives back
fn FX_STILL() -> int { return 131072 }     // what has moved away is not given back
fn FX_MARK() -> int { return 262144 }      // what moved away on some paths or in part is marked
fn FX_ARGS() -> int { return 524288 }      // arguments are in use until the call returns
fn FX_CLOSED() -> int { return 1048576 }   // closed functions keep nothing and take nothing (what callers must expect of them is in mt_open: new memory in every `mut` parameter)
fn FX_DEEP() -> int { return 2097152 }     // a copy keeps the views inside
fn FX_FLOWS() -> int { return 4194304 }    // facts about what refers to what, about changes, growth, owners, taken arguments
fn FX_WRITES() -> int { return 8388608 }
fn FX_APPENDS() -> int { return 16777216 }
fn FX_TAKES() -> int { return 67108864 }
fn FX_EXCL() -> int { return 134217728 }   // rule X
fn FX_ADDR() -> int { return 268435456 }   // an address sees the place itself
fn FX_OLD() -> int { return 536870912 }    // facts about views of a value that a parameter does not have any more
fn FX_BELOW() -> int { return 1073741824 } // facts that say "somewhere below"
fn FX_GROUP() -> int { return 1 << 31 }    // functions that call each other are solved until nothing changes
fn FX_LOOP() -> int { return 1 << 32 }     // the way back in loops
fn FX_LEFT() -> int { return 1 << 33 }     // an argument is still there when the callee does not take it
fn FX_OUT() -> int { return 1 << 34 }      // the original of an element that left by a copy is given back only when nobody sees it
fn FX_VOID() -> int { return 1 << 35 }     // a result that nobody wants needs a region too
// Keep mutation switches separate from the FL_* driver modes below.
fn FX_TWO() -> int { return 1 << 39 }      // costs only: two owners never have the same memory
fn FX_STAY() -> int { return 1 << 40 }     // ... as long as nothing left the one that is looked at
fn FX_GIVEN() -> int { return 1 << 36 }    // the region of a taken argument is the one it is taken to
fn FL_PLAIN() -> int { return 1 << 37 }    // no rule: who uses the answers cannot mark what has moved away (mt_clear), so it is not given back
fn FL_COPIES() -> int { return 1 << 38 }   // no rule: every value that is taken is a deep copy; the analysis only says in which region it lies

// Reasons for a copy decision (stored in FlGets.wk / FlState.cp)
fn FC_NEED() -> int { return 1 }       // Rule M: value needed/owned while still used later
fn FC_CHANGE() -> int { return 2 }     // Rule S: source place changed while alias still read
fn FC_SELF() -> int { return 3 }       // Rule V: value/result cannot hold view of memory it owns
fn FC_HOME() -> int { return 4 }       // Region / lock / task / closed boundary
fn FC_SOFT() -> int { return 5 }       // Short-lived region soft copy in fl_homes / fl_grows
fn FC_COMPLEX() -> int { return 6 }    // Solver fallback fl_all
fn FC_COARSE() -> int { return 7 }     // Whole-instance coarse fallback f.coarse == 1

fn fl_off(f: FlState, rule: int) -> bool { return (f.off & rule) != 0 }

// ---- creation -----------------------------------------------------------------------------------------------------------------------
fn flow_make() -> FlState {
    let e = 1024
    return FlState {
        op: FlOps { k: ints_new(e), n: ints_new(e), g: ints_new(e), f: ints_new(e), ev: ints_new(e), sc: ints_new(e), b: ints_new(e), bf: ints_new(e), bn: ints_new(e), lf: ints_new(e), ln: ints_new(e), snap: ints_new(e) },
        gt: fl_gets(), vr: FlVars { k: ints_new(256), sc: ints_new(256), root: ints_new(256), o: ints_new(256), v: ints_new(256), eq: ints_new(256), own: ints_new(256), q: ints_new(256), def: ints_new(256), cell: ints_new(256), mark: ints_new(256) },
        nd: FlNodes { v: ints_new(e), p: ints_new(e), end: ints_new(e), up: ints_new(e), c0: ints_new(e), a0: ints_new(e), e0: ints_new(e), tk: ints_new(e), tch: ints_new(e), tsib: ints_new(e), tno: ints_new(e), slots: i64_buf(4096), stamp: 0, n: 0 },
        bk: FlBlocks { first: ints_new(256), n: ints_new(256), order: ints_new(256), seen: ints_new(256), bits: ints_new(4096), sd: ints_new(64), mark: ints_new(256), stamp: 0, work: 0, lw: 0, fw: 0, fb: 0, cur: 0, cw: 0, bn: 0 },
        rw: FlRows { o: ints_new(256), r: ints_new(256), l: ints_new(256), g: ints_new(256), b: ints_new(256), x: ints_new(256), y: ints_new(256), z: ints_new(256), stamp: 0, raw: 0, again: 0, two: ints_new(16), steps: 0 },
        ho: FlHold { g: ints_new(e), form: ints_new(e), path: ints_new(e), low: ints_new(e), up: ints_new(e), at: ints_new(e), addr: ints_new(e) },
        li: ints_new(e), sn: ints_new(e), need: ints_new(256), chg: ints_new(256), mine: ints_new(16), so: ints_new(64), mk: ints_new(64),
        fa: ints_new(64), ar: ints_new(16), ov: ints_new(16), st: ints_new(256), cl: ints_new(256),
        inst: 0, vn: 0, version: 1, coarse: 0, off: 0, rounds: 0, npar: 0, closed: 0, news: 0, er: ints_new(64), cp: ints_new(64), big: 0
    }
}
fn fl_gets() -> FlGets {
    let e = 1024
    return FlGets { d: ints_new(e), s: ints_new(e), f: ints_new(e), op: ints_new(e), pt: ints_new(e), dep: ints_new(e), m: ints_new(e), dead: ints_new(e), c: ints_new(e), a: ints_new(e),
                    byc: ints_new(e), bya: ints_new(e), e: ints_new(e), sf: ints_new(e), sn: ints_new(e), vis: ints_new(e), vp: ints_new(e), hf: ints_new(e), hn: ints_new(e), hv: ints_new(e), soft: ints_new(e), clr: ints_new(e), wk: ints_new(e), we: ints_new(e) }
}

fn fl_clear(mut f: FlState) {
    f.op.k.n = 0 ; f.op.n.n = 0 ; f.op.g.n = 0 ; f.op.f.n = 0 ; f.op.ev.n = 0 ; f.op.sc.n = 0 ; f.op.b.n = 0
    f.op.bf.n = 0 ; f.op.bn.n = 0 ; f.op.lf.n = 0 ; f.op.ln.n = 0 ; f.op.snap.n = 0
    f.gt.d.n = 0 ; f.gt.s.n = 0 ; f.gt.f.n = 0 ; f.gt.op.n = 0 ; f.gt.pt.n = 0 ; f.gt.dep.n = 0 ; f.gt.m.n = 0 ; f.gt.dead.n = 0
    f.gt.vis.n = 0 ; f.gt.vp.n = 0 ; f.gt.hf.n = 0 ; f.gt.hn.n = 0 ; f.gt.hv.n = 0 ; f.gt.sf.n = 0 ; f.gt.sn.n = 0 ; f.gt.e.n = 0 ; f.gt.soft.n = 0 ; f.gt.clr.n = 0
    f.gt.wk.n = 0 ; f.gt.we.n = 0
    f.vr.k.n = 0 ; f.vr.sc.n = 0 ; f.vr.root.n = 0 ; f.vr.o.n = 0 ; f.vr.v.n = 0 ; f.vr.eq.n = 0 ; f.vr.own.n = 0 ; f.vr.def.n = 0 ; f.vr.mark.n = 0 ; f.vr.cell.n = 0
    f.bk.first.n = 0 ; f.bk.n.n = 0 ; f.bk.order.n = 0
    f.li.n = 0 ; f.sn.n = 0 ; f.need.n = 0 ; f.chg.n = 0 ; f.mine.n = 0 ; f.so.n = 0 ; f.cl.n = 0 ; f.ov.n = 0
}

// ---- bits: numbers lo .. hi - 1 of the set that begins at word `base` ----------------------------------------------------------------------
fn bit_mask(lo: int, n: int) -> int { if n >= 64 { return 0 - 1 } ; return ((1 << n) - 1) << lo }

fn bits_set(mut s: Ints, base: int, lo: int, hi: int) {
    mut i = lo
    while i < hi {
        let w = base + (i >> 6)
        let n = min2(hi - i, 64 - (i & 63))
        s.d[w] = bor(s.d[w], bit_mask(i & 63, n))
        i += n
    }
}
fn bits_cut(mut s: Ints, base: int, lo: int, hi: int) {
    mut i = lo
    while i < hi {
        let w = base + (i >> 6)
        let n = min2(hi - i, 64 - (i & 63))
        s.d[w] = s.d[w] & ~bit_mask(i & 63, n)
        i += n
    }
}
fn bits_any(s: Ints, base: int, lo: int, hi: int) -> bool {
    mut i = lo
    while i < hi {
        let n = min2(hi - i, 64 - (i & 63))
        if (s.d[base + (i >> 6)] & bit_mask(i & 63, n)) != 0 { return true }
        i += n
    }
    return false
}
fn bit_at(s: Ints, base: int, i: int) -> bool { return ((s.d[base + (i >> 6)] >> (i & 63)) & 1) == 1 }

// ---- the program of ops --------------------------------------------------------------------------------------------------------------------------
fn fl_hidden(mut f: FlState, kind: int, sc: int) -> int {
    ints_push(f.vr.sc, sc)
    ints_push(f.vr.root, 0 - 1)
    ints_push(f.vr.eq, 0)
    ints_push(f.vr.own, 0)
    ints_push(f.vr.def, 0 - 1)
    ints_push(f.vr.mark, 0)
    ints_push(f.vr.cell, 0)
    return ints_push(f.vr.k, kind)
}

fn fl_op(mut t: Mt, mut f: FlState, k: int, place: int, flags: int, e: int) -> int {
    mut p = place >> 32
    mut fl = flags
    if t.pa.step.d[p] == PS_BELOW() {
        p = t.pa.up.d[p]
        fl = bor(fl, FF_LOOSE())
    }
    ints_push(f.op.n, (place & 4294967295) + (p << 32))
    ints_push(f.op.g, 0 - 1)
    ints_push(f.op.f, fl)
    ints_push(f.op.ev, e)
    ints_push(f.op.sc, t.ev.pl.d[e] >> 32)
    ints_push(f.op.b, t.ev.pl.d[e] & 4294967295)
    ints_push(f.op.bf, 0) ; ints_push(f.op.bn, 0) ; ints_push(f.op.lf, 0) ; ints_push(f.op.ln, 0) ; ints_push(f.op.snap, 0 - 1)
    if k == FO_DEF() { f.vr.def.d[place & 4294967295] = t.ev.pl.d[e] & 4294967295 }
    return ints_push(f.op.k, k)
}

fn fl_get(mut t: Mt, mut f: FlState, to: int, from: int, flags: int, pt: int, e: int) -> int {
    mut fl = flags
    mut p = to >> 32
    mut q = from >> 32
    if t.pa.step.d[p] == PS_BELOW() {
        p = t.pa.up.d[p]
        fl = bor(fl, FG_LD())
    }
    if t.pa.step.d[q] == PS_BELOW() {
        q = t.pa.up.d[q]
        fl = bor(fl, FG_LS())
    }
    let o = fl_op(t, f, FO_GET(), (to & 4294967295) + (p << 32), 0, e)
    // The type of what comes tells what the place had before
    if o > 0 && (fl & (TR_OO() + TR_VO())) == 0 { if f.op.k.d[o - 1] == FO_SET() && f.op.n.d[o - 1] == f.op.n.d[o] { f.op.f.d[o - 1] = bor(f.op.f.d[o - 1], FF_VIEW()) } }
    ints_push(f.gt.d, (to & 4294967295) + (p << 32))
    ints_push(f.gt.s, (from & 4294967295) + (q << 32))
    ints_push(f.gt.f, fl)
    ints_push(f.gt.op, o)
    ints_push(f.gt.pt, pt)
    ints_push(f.gt.dep, 0) ; ints_push(f.gt.m, 0) ; ints_push(f.gt.dead, 0) ; ints_push(f.gt.vis, 0) ; ints_push(f.gt.vp, 0)
    ints_push(f.gt.hf, 0) ; ints_push(f.gt.hn, 0) ; ints_push(f.gt.hv, 0) ; ints_push(f.gt.sf, 0) ; ints_push(f.gt.sn, 0) ; ints_push(f.gt.e, 0 - 1)
    ints_push(f.gt.soft, 0) ; ints_push(f.gt.clr, 0)
    ints_push(f.gt.wk, 0) ; ints_push(f.gt.we, 0 - 1)
    let g = f.gt.d.n - 1
    f.op.g.d[o] = g
    return g
}

// Flags of a get from those of the trace
fn fl_flags(fl: int) -> int {
    let own = fl & MV_OWN()
    let see = fl & MV_SEE()
    mut r = own + see
    if (fl & MF_LOOK()) != 0 { r = TR_OV() + see }
    if (fl & MF_THRU()) != 0 { r = own * 8 + see }
    if (fl & MF_ADDR()) != 0 { r = bor(r, FG_ADDR() + (if (fl & MF_THRU()) != 0 { TR_VO() } else { TR_OO() })) }
    if (fl & MF_EACH()) != 0 { r += FG_EACH() }
    if (fl & MF_OUT()) != 0 { r += FG_OUT() }
    if (fl & MF_KEEP()) != 0 { r += FG_NEED() }
    if (fl & MV_RES()) != 0 {                                           // the entry of a resource is memory with one owner
        if (r & 15) != 0 { r += FG_MIX() }
        r = bor(r, FG_RES() + TR_OO())
    }
    if (fl & MF_FLAT()) != 0 { r += FG_FLAT() }
    if (fl & MF_PART()) != 0 { r += FG_PART() }
    if (fl & MF_ONLY()) != 0 { r += FG_ONLY() }
    if (fl & MF_RAW()) != 0 { r += FG_RAW() }
    return r
}

fn fl_event(mut t: Mt, mut f: FlState, e: int) {
    let op = t.ev.op.d[e]
    let k = op & 255
    let fl = (op >> 8) & 65535
    let a = t.ev.a.d[e]
    let pt = t.ev.pt.d[e]
    let row = t.iv.pfirst.d[f.inst] + pt
    if k == ME_USE() || k == ME_FINISH() || k == ME_EXCL() { fl_op(t, f, FO_USE(), a, 0, e) ; return }
    if k == ME_GET() { fl_get(t, f, a, t.ev.b.d[e], fl_flags(fl), row, e) ; return }
    if k == ME_DEF() { fl_op(t, f, FO_DEF(), a, 0, e) ; return }
    if k == ME_NEW() {
        fl_op(t, f, FO_NEW(), a, 0, e)
        fl_made(f, a & 4294967295, fl_new_side(t, f, a, fl))
        return
    }
    if k == ME_APPEND() {
        // The region of a view (region_of): what it will look at is made there
        let av = t.ev.a.d[e] & 4294967295
        if t.va.class.d[t.iv.vfirst.d[f.inst] + av] == MC_VIEW() { fl_made(f, av, 3) }
        fl_op(t, f, FO_APPEND(), a, 0, e)
        fl_made(f, a & 4294967295, 1)
        return
    }
    if k == ME_SET() { fl_op(t, f, FO_SET(), a, 0, e) ; return }
    if k == ME_DROP() {
        let c = t.va.class.d[t.iv.vfirst.d[f.inst] + (a & 4294967295)]
        fl_op(t, f, FO_DROP(), a, FF_LOOSE() + (if c == MC_VIEW() || c == MC_PLAIN() { FF_VIEW() } else { 0 }), e)
        return
    }
    if k == ME_CALL() { fl_call(t, f, e, pt) ; return }
    if k == ME_WRITE() {
        let below = (fl & MF_BELOW()) != 0
        fl_op(t, f, FO_WRITE(), a, if below { FF_LOOSE() } else { 0 }, e)
        // A lock is given back: from now on others read and change what it holds
        if below && f.vr.k.d[a & 4294967295] == MK_SHARED() { fl_op(t, f, FO_USE(), a, 0, e) }
        return
    }
    if k == ME_RETURN() {
        for i in irange(0, f.npar) { if f.vr.k.d[i] == MK_MUT() { fl_op(t, f, FO_RET(), i, 0, e) } }
        let r = t.iv.res.d[f.inst]
        if r >= 0 { fl_op(t, f, FO_RET(), r, 0, e) }
    }
}

// Memory was made for variable v: 1 = it owns it, 2 = it only sees it, 3 = one or the other: then both kinds have one home
fn fl_made(mut f: FlState, v: int, side: int) {
    f.vr.cell.d[v] = bor(f.vr.cell.d[v], side)
    if side == 3 && !fl_off(f, FX_BOTH()) { f.vr.eq.d[v] = 1 }
}
fn fl_new_side(t: Mt, f: FlState, a: int, fl: int) -> int {
    if (fl & (MV_OWN() + MV_SEE())) != 0 { return fl & (MV_OWN() + MV_SEE()) }
    let v = a & 4294967295
    if v >= t.iv.vn.d[f.inst] { return 3 }
    let c = t.va.class.d[t.iv.vfirst.d[f.inst] + v]
    if c == MC_VIEW() { return 2 }
    return if (a >> 32) == 0 { 1 } else { 3 }
}

// ---- calls ---------------------------------------------------------------------------------------------------------------------------------------------
fn place_add(mut t: Mt, a: int, p: int) -> int {
    if p == 0 { return a }
    return (a & 4294967295) + (path_join(t.pa, a >> 32, p) << 32)
}

// Place of parameter i in the call that is being replaced; -1 = the result, -2 = memory that never changes
fn fl_arg(f: FlState, i: int, res: int) -> int {
    if i == 0 - 1 { return res }
    if i < 0 || i >= f.ar.n { return 0 - 1 }
    return f.ar.d[i]
}

// Order: arguments, what the callee reads and changes, what refers to what afterwards, the result
fn fl_call(mut t: Mt, mut f: FlState, e: int, c: int) {
    let sc = t.ev.pl.d[e] >> 32
    let n = t.ca.n.d[c]
    let a0 = t.ca.first.d[c]
    let pt = t.iv.pfirst.d[f.inst] + t.ca.pt.d[c]
    let cf = t.ca.flags.d[c]
    f.fa.n = 0
    mut x = t.iv.fact.d[t.ca.to.d[c]]
    while x >= 0 {
        ints_push(f.fa, x)
        x = t.su.next.d[x]
    }
    f.ar.n = 0
    for i in irange(0, n) {
        let a = t.ca.a.d[a0 + i]
        let af = t.ca.af.d[a0 + i]
        if a < 0 || (af & MF_MUT()) != 0 { ints_push(f.ar, a) ; continue }
        let v = fl_hidden(f, MK_TEMP(), sc)
        fl_op(t, f, FO_DEF(), v, FF_LATE(), e)
        fl_get(t, f, v, a, bor(fl_flags(af), if mt_has(t, t.ca.to.d[c], MU_TAKES(), i) && !fl_off(f, FX_TAKES()) { FG_TAKE() + (if (af & MV_RES()) != 0 { FG_NEED() } else { 0 }) } else { 0 }), pt + i, e)
        ints_push(f.ar, v)
    }
    fl_args_used(t, f, e)
    if fl_effects(t, f, e) { fl_args_used(t, f, e) }
    let res = t.ca.res.d[c]
    mut r = 0 - 1
    if res >= 0 || (mt_wants_d(t, t.ca.to.d[c]) && !fl_off(f, FX_VOID())) {                         // without a variable the result still needs a region
        r = fl_hidden(f, MK_TEMP(), sc)
        fl_op(t, f, FO_DEF(), r, FF_LATE(), e)
        if mt_has(t, t.ca.to.d[c], MU_FRESH(), 0) { fl_made(f, r, 3) }
    }
    fl_flows_in(t, f, e, r, 0)
    fl_flows_in(t, f, e, r, 1)
    fl_wishes(t, f, r)
    ints_push(f.cl, c)
    ints_push(f.cl, e)
    ints_push(f.cl, r)
    let got = ints_push(f.cl, 0 - 1)
    ints_push(f.cl, pt)
    if res < 0 { return }
    if (cf & MF_TASK()) == 0 { f.cl.d[got] = fl_get(t, f, res, r, fl_flags(cf & (MV_OWN() + MV_SEE() + MV_RES() + MF_FLAT())), pt + n, e) ; return }
    f.cl.d[got] = fl_get(t, f, res + (mt_field(t, 0, 0) << 32), r, fl_flags(cf & (MV_OWN() + MV_SEE() + MF_FLAT())), pt + n, e)
    for i in irange(0, n) {
        if t.ca.a.d[a0 + i] < 0 { continue }
        fl_get(t, f, res + (mt_field(t, 0, 1) << 32), f.ar.d[i], TR_OO() + TR_VV() + FG_WEAK() + FG_FIX(), 0 - 1, e)
    }
}

fn fl_args_used(mut t: Mt, mut f: FlState, e: int) { if fl_off(f, FX_ARGS()) { return } ; for i in irange(0, f.ar.n) { if f.ar.d[i] >= 0 { fl_op(t, f, FO_USE(), f.ar.d[i], FF_LATE(), e) } } }

fn fl_effects(mut t: Mt, mut f: FlState, e: int) -> bool {
    mut any = false
    for j in irange(0, f.fa.n) {
        let x = f.fa.d[j]
        let k = t.su.kind.d[x]
        if k != MU_WRITES() && k != MU_APPENDS() && k != MU_NEWS() { continue }
        let a = fl_arg(f, t.su.i.d[x], 0 - 1)
        if a < 0 { continue }
        if k == MU_NEWS() { fl_made(f, a & 4294967295, 3) ; continue }
        if fl_off(f, if k == MU_WRITES() { FX_WRITES() } else { FX_APPENDS() }) { continue }
        mut low = if (t.su.flags.d[x] & MF_BELOW()) != 0 && !fl_off(f, FX_BELOW()) { FF_LOOSE() + FF_LATE() } else { FF_LATE() }
        if k == MU_APPENDS() && (t.su.flags.d[x] & MF_OUT()) != 0 { low += FF_KEPT() }
        fl_op(t, f, if k == MU_WRITES() { FO_WRITE() } else { FO_APPEND() }, place_add(t, a, t.su.p.d[x]), low, e)
        any = true
    }
    return any
}

// The callee wants one of the regions handed to it to live as long as another one: pairs of variables
fn fl_wishes(t: Mt, mut f: FlState, r: int) {
    for j in irange(0, f.fa.n) {
        let x = f.fa.d[j]
        if t.su.kind.d[x] != MU_OVER() { continue }
        let a = fl_arg(f, t.su.i.d[x], r)
        let b = fl_arg(f, t.su.j.d[x], r)
        if a < 0 || b < 0 { continue }
        ints_push(f.ov, a & 4294967295)
        ints_push(f.ov, b & 4294967295)
        // The callee makes new memory there, owned or seen. Not so for arguments it takes
        if ((a & 4294967295) < f.vn || a == r) && !fl_off(f, FX_BOTH()) { f.vr.eq.d[a & 4294967295] = 1 }
        if ((b & 4294967295) < f.vn || b == r) && !fl_off(f, FX_BOTH()) { f.vr.eq.d[b & 4294967295] = 1 }
    }
}

// The callee leaves something of one argument in the result or in another argument. What it handed on completely comes last (once = 1),
// so that what else refers to the same memory is known by then
fn fl_flows_in(mut t: Mt, mut f: FlState, e: int, r: int, once: int) {
    for j in irange(0, f.fa.n) {
        let x = f.fa.d[j]
        if t.su.kind.d[x] != MU_FLOWS() || fl_off(f, FX_FLOWS()) { continue }
        let fl = t.su.flags.d[x]
        if (fl & (MF_OUT() + MF_KEEP())) == MF_OUT() && fl_off(f, FX_OLD()) { continue }
        if ((fl & MF_KEEP()) != 0) != (once == 1) { continue }
        let i = t.su.i.d[x]
        mut from = fl_arg(f, i, r)
        if i == 0 - 2 { from = fl_hidden(f, MK_STATIC(), 0) }
        let dest = fl_arg(f, t.su.j.d[x], r)
        if from < 0 || dest < 0 { continue }
        mut g = (fl & MF_LOOK()) / 2 + (fl & MV_SEE())
        if (fl & MF_THRU()) != 0 { g += TR_VO() }
        if (fl & MV_OWN()) != 0 { g += TR_OO() }
        g += FG_WEAK() + FG_FIX()
        if once == 1 { g += FG_ONCE() }
        if i >= 0 && (once == 1 || (fl & MF_OUT()) != 0) { if (t.ca.af.d[t.ca.first.d[t.ev.pt.d[e]] + i] & MF_MUT()) != 0 { g += FG_OUT() } }
        if (fl & MF_BELOW()) != 0 && !fl_off(f, FX_BELOW()) { g += FG_LD() + FG_LS() }
        fl_get(t, f, place_add(t, dest, t.su.q.d[x]), place_add(t, from, t.su.p.d[x]), g, 0 - 1, e)
    }
}

// ---- places become numbers ----------------------------------------------------------------------------------------------------------------------------------
// First number of a place, with all places above it
fn fl_tmp(mut t: Mt, mut f: FlState, key: int) -> int {
    let mask = len(f.nd.slots) - 1
    mut at = ((key ^ (key >> 29)) * 40503 + (key >> 32)) & mask
    while (f.nd.slots[at] >> 32) == f.nd.stamp {
        let i = f.nd.slots[at] & 4294967295
        if f.nd.tk.d[i] == key { return i }
        at = (at + 1) & mask
    }
    let made = ints_push(f.nd.tk, key)
    f.nd.slots[at] = made + (f.nd.stamp << 32)
    ints_push(f.nd.tch, 0 - 1)
    ints_push(f.nd.tsib, 0 - 1)
    ints_push(f.nd.tno, 0)
    if f.nd.tk.n * 2 > mask { fl_slots(f) }
    let v = key & 4294967295
    let p = key >> 32
    if p == 0 { f.vr.root.d[v] = made ; return made }
    let above = fl_tmp(t, f, v + (t.pa.up.d[p] << 32))
    f.nd.tsib.d[made] = f.nd.tch.d[above]
    f.nd.tch.d[above] = made
    return made
}
fn fl_slots(mut f: FlState) {
    mut fresh = i64_buf(len(f.nd.slots) * 2)
    let mask = len(fresh) - 1
    for i in irange(0, f.nd.tk.n) {
        let key = f.nd.tk.d[i]
        mut at = ((key ^ (key >> 29)) * 40503 + (key >> 32)) & mask
        while fresh[at] != 0 { at = (at + 1) & mask }
        fresh[at] = i + (f.nd.stamp << 32)
    }
    f.nd.slots = fresh
}

// The node of a place; -1 - node of the nearest place above it when nothing in the function names the place itself
fn fl_node(t: Mt, f: FlState, v: int, path: int) -> int {
    let mask = len(f.nd.slots) - 1
    mut p = path
    while true {
        let key = v + (p << 32)
        mut at = ((key ^ (key >> 29)) * 40503 + (key >> 32)) & mask
        while (f.nd.slots[at] >> 32) == f.nd.stamp {
            let i = f.nd.slots[at] & 4294967295
            if f.nd.tk.d[i] == key {
                if p == path { return f.nd.tno.d[i] }
                return 0 - 1 - f.nd.tno.d[i]
            }
            at = (at + 1) & mask
        }
        if p == 0 { return 0 - 1 }
        p = t.pa.up.d[p]
    }
    return 0 - 1
}

fn fl_nodes(mut t: Mt, mut f: FlState) {
    f.nd.stamp += 1
    f.nd.tk.n = 0 ; f.nd.tch.n = 0 ; f.nd.tsib.n = 0 ; f.nd.tno.n = 0
    for v in irange(0, f.vr.k.n) { fl_tmp(t, f, v) }
    for o in irange(0, f.op.k.n) { f.op.n.d[o] = fl_tmp(t, f, f.op.n.d[o]) }
    for g in irange(0, f.gt.d.n) {
        f.gt.d.d[g] = fl_tmp(t, f, f.gt.d.d[g])
        f.gt.s.d[g] = fl_tmp(t, f, f.gt.s.d[g])
    }
    let n = f.nd.tk.n
    f.nd.n = n
    ints_fill(f.nd.v, n, 0) ; ints_fill(f.nd.p, n, 0) ; ints_fill(f.nd.end, n, 0) ; ints_fill(f.nd.up, n, 0 - 1)
    mut at = 0
    for v in irange(0, f.vr.k.n) {
        f.st.n = 0
        ints_push(f.st, f.vr.root.d[v])
        ints_push(f.st, 0 - 1)
        f.vr.root.d[v] = at
        while f.st.n > 0 {
            let above = ints_pop(f.st)
            let i = ints_pop(f.st)
            f.nd.tno.d[i] = at
            f.nd.v.d[at] = v
            f.nd.p.d[at] = f.nd.tk.d[i] >> 32
            f.nd.up.d[at] = above
            mut ch = f.nd.tch.d[i]
            while ch >= 0 {
                ints_push(f.st, ch)
                ints_push(f.st, at)
                ch = f.nd.tsib.d[ch]
            }
            at += 1
        }
    }
    // A node ends where its last descendant ends; descendants have higher numbers
    for i in irange(0, n) { f.nd.end.d[i] = i + 1 }
    mut j = n - 1
    while j > 0 {
        let u = f.nd.up.d[j]
        if u >= 0 { if f.nd.end.d[u] < f.nd.end.d[j] { f.nd.end.d[u] = f.nd.end.d[j] } }
        j -= 1
    }
    for o in irange(0, f.op.k.n) { f.op.n.d[o] = f.nd.tno.d[f.op.n.d[o]] }
    for g in irange(0, f.gt.d.n) {
        f.gt.d.d[g] = f.nd.tno.d[f.gt.d.d[g]]
        f.gt.s.d[g] = f.nd.tno.d[f.gt.s.d[g]]
    }
    fl_ranks(f, n)
}

// Gets in the order of their destinations and of their sources: what concerns a place and everything below it is an interval of bits
fn fl_ranks(mut f: FlState, n: int) {
    let m = f.gt.d.n
    ints_fill(f.nd.c0, n + 2, 0) ; ints_fill(f.nd.a0, n + 2, 0) ; ints_fill(f.nd.e0, n + 2, 0)
    ints_fill(f.gt.c, m, 0) ; ints_fill(f.gt.a, m, 0) ; ints_fill(f.gt.byc, m, 0) ; ints_fill(f.gt.bya, m, 0)
    for g in irange(0, m) {
        f.nd.c0.d[f.gt.d.d[g] + 2] += 1
        f.nd.a0.d[f.gt.s.d[g] + 2] += 1
        if (f.gt.f.d[g] & FG_EACH()) != 0 { f.nd.e0.d[f.gt.s.d[g] + 2] += 1 }
    }
    for i in irange(2, n + 2) {
        f.nd.c0.d[i] += f.nd.c0.d[i - 1]
        f.nd.a0.d[i] += f.nd.a0.d[i - 1]
        f.nd.e0.d[i] += f.nd.e0.d[i - 1]
    }
    for g in irange(0, m) {
        let d = f.gt.d.d[g]
        let s = f.gt.s.d[g]
        f.gt.c.d[g] = f.nd.c0.d[d + 1]
        f.gt.byc.d[f.nd.c0.d[d + 1]] = g
        f.nd.c0.d[d + 1] += 1
        f.gt.a.d[g] = f.nd.a0.d[s + 1]
        f.gt.bya.d[f.nd.a0.d[s + 1]] = g
        f.nd.a0.d[s + 1] += 1
        if (f.gt.f.d[g] & FG_EACH()) != 0 {
            f.gt.e.d[g] = f.nd.e0.d[s + 1]
            f.nd.e0.d[s + 1] += 1
        }
    }
}

// ---- order of the blocks ------------------------------------------------------------------------------------------------------------------------------------------
// f.bk.order: blocks that can be reached, successors first
fn fl_order(mut t: Mt, mut f: FlState) {
    let b0 = t.iv.bfirst.d[f.inst]
    ints_fill(f.bk.seen, f.bk.bn, 0)
    f.bk.order.n = 0
    f.st.n = 0
    if f.bk.bn == 0 { return }
    ints_push(f.st, 0)
    f.bk.seen.d[0] = 1
    while f.st.n > 0 {
        let b = f.st.d[f.st.n - 1]
        let i = f.bk.seen.d[b] - 1
        if i < t.bl.sn.d[b0 + b] {
            f.bk.seen.d[b] += 1
            let to = t.bl.succ.d[t.bl.sfirst.d[b0 + b] + i]
            if f.bk.seen.d[to] == 0 {
                f.bk.seen.d[to] = 1
                ints_push(f.st, to)
            }
        } else {
            f.st.n -= 1
            ints_push(f.bk.order, b)
        }
    }
}

// ---- which places are alive ------------------------------------------------------------------------------------------------------------------------------------------
fn nd_el(t: Mt, f: FlState, n: int) -> int { return t.pa.el.d[f.nd.p.d[n]] }

// Everything at and below the node gets a new value: it is not alive before, in a set of nodes and visiting gets
fn live_cut(mut f: FlState, base: int, n: int) {
    let to = f.nd.end.d[n]
    bits_cut(f.bk.bits, base, n, to)
    bits_cut(f.bk.bits, base, f.nd.n + f.nd.e0.d[n], f.nd.n + f.nd.e0.d[to])
}
fn live_add(mut f: FlState, base: int, n: int) { bits_set(f.bk.bits, base, n, f.nd.end.d[n]) }

// Is something at or below the node read later, or something above it? Visiting gets of a container count except `me`
fn live_at(f: FlState, s: Ints, base: int, n: int, me: int) -> bool {
    let to = f.nd.end.d[n]
    if bits_any(s, base, n, to) { return true }
    if f.nd.e0.d[f.nd.n] == 0 || fl_off(f, FX_EACH()) { return false }
    for i in irange(f.nd.e0.d[n], f.nd.e0.d[to]) { if i != me { if bit_at(s, base, f.nd.n + i) { return true } } }
    mut u = f.nd.up.d[n]
    while u >= 0 {
        for i in irange(f.nd.e0.d[u], f.nd.e0.d[u + 1]) { if i != me { if bit_at(s, base, f.nd.n + i) { return true } } }
        u = f.nd.up.d[u]
    }
    return false
}

// Is the destination of the get replaced completely by it?
fn fl_strong(t: Mt, f: FlState, g: int) -> bool { return (f.gt.f.d[g] & (FG_WEAK() + FG_LD())) == 0 && nd_el(t, f, f.gt.d.d[g]) == 0 }

// The set before op o from the set after it
fn live_step(t: Mt, mut f: FlState, base: int, o: int) {
    let k = f.op.k.d[o]
    let n = f.op.n.d[o]
    if k == FO_GET() {
        let g = f.op.g.d[o]
        if fl_strong(t, f, g) { live_cut(f, base, n) }
        if (f.gt.f.d[g] & FG_EACH()) != 0 { bits_set(f.bk.bits, base, f.nd.n + f.gt.e.d[g], f.nd.n + f.gt.e.d[g] + 1) } else { live_add(f, base, f.gt.s.d[g]) }
        return
    }
    if k == FO_DEF() { live_cut(f, base, n) ; return }
    let whole = nd_el(t, f, n) == 0 && (f.op.f.d[o] & FF_LOOSE()) == 0
    if k == FO_NEW() { return }
    if k == FO_SET() { if whole { live_cut(f, base, n) } else { live_add(f, base, n) } ; return }
    if k == FO_WRITE() { if whole { return } }
    if k == FO_DROP() { return }
    live_add(f, base, n)
}

fn fl_live(t: Mt, mut f: FlState) {
    let w = f.bk.lw
    let n = f.bk.bn
    let lg = 0
    let lk = n * w
    let li = 2 * n * w
    let lo = 3 * n * w
    // gen: the step from the empty set; kill: what is missing after the step from the full set
    for x in irange(0, f.bk.order.n) {
        let b = f.bk.order.d[x]
        for i in irange(lk + b * w, lk + b * w + w) { f.bk.bits.d[i] = 0 - 1 }
        mut o = f.bk.first.d[b] + f.bk.n.d[b]
        while o > f.bk.first.d[b] {
            o -= 1
            live_step(t, f, lg + b * w, o)
            live_step(t, f, lk + b * w, o)
        }
    }
    let b0 = t.iv.bfirst.d[f.inst]
    mut again = true
    while again {
        again = false
        for y in irange(0, f.bk.order.n) {
            let c = f.bk.order.d[y]
            for j in irange(0, t.bl.sn.d[b0 + c]) {
                let to = li + t.bl.succ.d[t.bl.sfirst.d[b0 + c] + j] * w
                for i in irange(0, w) { f.bk.bits.d[lo + c * w + i] = bor(f.bk.bits.d[lo + c * w + i], f.bk.bits.d[to + i]) }
            }
            for i in irange(c * w, c * w + w) {
                let set = bor(f.bk.bits.d[lg + i], f.bk.bits.d[lo + i] & f.bk.bits.d[lk + i])
                if set != f.bk.bits.d[li + i] {
                    f.bk.bits.d[li + i] = set
                    again = !fl_off(f, FX_LOOP())
                }
            }
        }
    }
}

// ---- which gets are valid ----------------------------------------------------------------------------------------------------------------------------------------------------
// Bit c(g): the destination of g still holds what g brought. Bit G + a(g): the source of g has not got another value since
fn valid_cut(mut f: FlState, base: int, n: int) {
    let to = f.nd.end.d[n]
    bits_cut(f.bk.bits, base, f.nd.c0.d[n], f.nd.c0.d[to])
    bits_cut(f.bk.bits, base, f.gt.d.n + f.nd.a0.d[n], f.gt.d.n + f.nd.a0.d[to])
}
fn valid_step(t: Mt, mut f: FlState, base: int, o: int) {
    let k = f.op.k.d[o]
    let n = f.op.n.d[o]
    if k == FO_DEF() { valid_cut(f, base, n) ; return }
    if k == FO_SET() { if nd_el(t, f, n) == 0 && (f.op.f.d[o] & FF_LOOSE()) == 0 { valid_cut(f, base, n) } ; return }
    if k != FO_GET() { return }
    let g = f.op.g.d[o]
    let strong = fl_strong(t, f, g)
    if strong { valid_cut(f, base, n) }
    let c = f.gt.c.d[g]
    bits_set(f.bk.bits, base, c, c + 1)
    let from = f.gt.s.d[g]
    if strong && from >= n && from < f.nd.end.d[n] { return }          // x = x.next: the source is gone
    let a = f.gt.d.n + f.gt.a.d[g]
    bits_set(f.bk.bits, base, a, a + 1)
}

fn fl_valid(t: Mt, mut f: FlState) {
    let w = f.bk.fw
    let n = f.bk.bn
    let fg = f.bk.fb
    let fk = fg + n * w
    let fi = fk + n * w
    for x in irange(0, f.bk.order.n) {
        let b = f.bk.order.d[x]
        for i in irange(fk + b * w, fk + b * w + w) { f.bk.bits.d[i] = 0 - 1 }
        for o in irange(f.bk.first.d[b], f.bk.first.d[b] + f.bk.n.d[b]) {
            valid_step(t, f, fg + b * w, o)
            valid_step(t, f, fk + b * w, o)
        }
    }
    let b0 = t.iv.bfirst.d[f.inst]
    mut again = true
    while again {
        again = false
        mut y = f.bk.order.n - 1
        while y >= 0 {
            let c = f.bk.order.d[y]
            for j in irange(0, t.bl.sn.d[b0 + c]) {
                let to = fi + t.bl.succ.d[t.bl.sfirst.d[b0 + c] + j] * w
                for i in irange(0, w) {
                    let set = bor(f.bk.bits.d[to + i], bor(f.bk.bits.d[fg + c * w + i], f.bk.bits.d[fi + c * w + i] & f.bk.bits.d[fk + c * w + i]))
                    if set != f.bk.bits.d[to + i] {
                        f.bk.bits.d[to + i] = set
                        again = !fl_off(f, FX_LOOP())
                    }
                }
            }
            y -= 1
        }
    }
}

// Room for all sets; 0 = the function is too large for them
fn fl_room(mut f: FlState) -> int {
    let n = f.bk.bn
    f.bk.lw = (f.nd.n + f.nd.e0.d[f.nd.n] + 63) >> 6
    f.bk.fw = (2 * f.gt.d.n + 63) >> 6
    f.bk.cw = (f.gt.d.n + 63) >> 6
    f.bk.fb = 4 * n * f.bk.lw
    f.bk.cur = f.bk.fb + 3 * n * f.bk.fw
    let all = f.bk.cur + f.bk.lw + f.bk.fw
    if all > 24000000 { return 0 }
    ints_fill(f.bk.bits, all, 0)
    return 1
}

// ---- what each op has to know -----------------------------------------------------------------------------------------------------------------------------------------------------
// The gets whose bits lo .. hi - 1 are set in the set of the walk
fn fl_take(mut f: FlState, lo: int, hi: int, src: int) {
    let base = f.bk.cur
    mut i = lo
    while i < hi {
        let n = min2(hi - i, 64 - (i & 63))
        mut w = f.bk.bits.d[base + (i >> 6)] & bit_mask(i & 63, n)
        mut j = i - (i & 63)
        while w != 0 {
            if (w & 65535) == 0 {
                w = (w >> 16) & 281474976710655
                j += 16
                continue
            }
            if (w & 1) == 1 { ints_push(f.li, if src == 1 { f.gt.bya.d[j - f.gt.d.n] } else { f.gt.byc.d[j] }) }
            w = (w >> 1) & 9223372036854775807
            j += 1
        }
        i += n
    }
}

// Valid gets that brought something to the node (src = 0) or took something from it (src = 1): at the node, above it, and below it when `below`
fn fl_near(mut f: FlState, n: int, src: int, below: bool) {
    let to = if below { f.nd.end.d[n] } else { n + 1 }
    let g = f.gt.d.n
    if src == 1 { fl_take(f, g + f.nd.a0.d[n], g + f.nd.a0.d[to], 1) } else { fl_take(f, f.nd.c0.d[n], f.nd.c0.d[to], 0) }
    mut u = f.nd.up.d[n]
    while u >= 0 {
        if src == 1 { fl_take(f, g + f.nd.a0.d[u], g + f.nd.a0.d[u + 1], 1) } else { fl_take(f, f.nd.c0.d[u], f.nd.c0.d[u + 1], 0) }
        u = f.nd.up.d[u]
    }
}

// Lists of valid gets at op o; then the snapshot of the valid gets
fn fl_note(t: Mt, mut f: FlState, o: int) {
    let k = f.op.k.d[o]
    if k == FO_DEF() || k == FO_USE() || k == FO_NEW() { return }
    let loose = (f.op.f.d[o] & FF_LOOSE()) != 0
    let el = nd_el(t, f, f.op.n.d[o])
    if k == FO_WRITE() || k == FO_APPEND() || k == FO_SET() { if loose || el > 0 || k == FO_APPEND() { ints_push(f.need, o) } }
    mut n = f.op.n.d[o]
    if k == FO_GET() {
        let g = f.op.g.d[o]
        n = f.gt.s.d[g]
        let kd = f.vr.k.d[f.nd.v.d[f.gt.d.d[g]]]
        if (f.gt.f.d[g] & (TR_OO() + TR_VO())) != 0 { if (f.gt.f.d[g] & FG_NEED()) != 0 || kd == MK_MUT() || kd == MK_SHARED() || (kd == MK_RESULT() && f.closed == 1) { ints_push(f.need, o) } }
    }
    let base = f.li.n
    f.op.bf.d[o] = base
    fl_near(f, n, 0, k == FO_GET() || k == FO_SET() || k == FO_DROP() || k == FO_RET() || loose)
    f.op.bn.d[o] = f.li.n - base
    f.op.lf.d[o] = f.li.n
    // What else refers to the source of a get matters only when the source hands over what it has
    if k != FO_GET() { fl_near(f, n, 1, true) } else { if fl_free(t, f, f.op.g.d[o]) { fl_near(f, n, 1, true) } }
    f.op.ln.d[o] = f.li.n - f.op.lf.d[o]
    if f.li.n - base > 4000 || f.li.n > 4000000 { f.big = 1 }
    if f.li.n == base { return }
    if k == FO_GET() { if !fl_free(t, f, f.op.g.d[o]) { return } }
    if k == FO_WRITE() || k == FO_SET() || k == FO_APPEND() || k == FO_RET() { ints_push(f.chg, o) }
    f.op.snap.d[o] = f.sn.n
    ints_room(f.sn, f.bk.cw + f.bk.lw)
    for i in irange(0, f.bk.cw) { ints_push(f.sn, f.bk.bits.d[f.bk.cur + i]) }
    f.sn.n += f.bk.lw
    if f.sn.n > 8000000 { f.big = 1 }
}

fn fl_lists(t: Mt, mut f: FlState) {
    let n = f.bk.bn
    fl_backwards(t, f, 0)
    let fi = f.bk.fb + 2 * n * f.bk.fw
    mut x = f.bk.order.n - 1
    while x >= 0 && f.big == 0 {
        let b = f.bk.order.d[x]
        for i in irange(0, f.bk.fw) { f.bk.bits.d[f.bk.cur + i] = f.bk.bits.d[fi + b * f.bk.fw + i] }
        for o in irange(f.bk.first.d[b], f.bk.first.d[b] + f.bk.n.d[b]) {
            fl_note(t, f, o)
            valid_step(t, f, f.bk.cur, o)
        }
        x -= 1
    }
    if f.big == 1 { return }
    fl_backwards(t, f, 1)
    fl_users(f)
}

// Backwards over all blocks. what = 0: which sources are dead after their get, 1: what is alive after the ops that have a snapshot
fn fl_backwards(t: Mt, mut f: FlState, what: int) {
    let lo = 3 * f.bk.bn * f.bk.lw
    for y in irange(0, f.bk.order.n) {
        let c = f.bk.order.d[y]
        for i in irange(0, f.bk.lw) { f.bk.bits.d[f.bk.cur + i] = f.bk.bits.d[lo + c * f.bk.lw + i] }
        mut p = f.bk.first.d[c] + f.bk.n.d[c]
        while p > f.bk.first.d[c] {
            p -= 1
            if what == 1 {
                let at = f.op.snap.d[p]
                if at >= 0 { for i in irange(0, f.bk.lw) { f.sn.d[at + f.bk.cw + i] = f.bk.bits.d[f.bk.cur + i] } }
            } else if f.op.k.d[p] == FO_GET() {
                let g = f.op.g.d[p]
                if fl_strong(t, f, g) { live_cut(f, f.bk.cur, f.op.n.d[p]) }
                f.gt.dead.d[g] = b2i(!live_at(f, f.bk.bits, f.bk.cur, f.gt.s.d[g], f.gt.e.d[g]))
            }
            live_step(t, f, f.bk.cur, p)
        }
    }
}

// For each get those that took from what it brought
fn fl_users(mut f: FlState) {
    let m = f.gt.d.n
    for g in irange(0, m) {
        let o = f.gt.op.d[g]
        for i in irange(f.op.bf.d[o], f.op.bf.d[o] + f.op.bn.d[o]) { f.gt.sn.d[f.li.d[i]] += 1 }
    }
    mut at = f.li.n
    for g in irange(0, m) {
        f.gt.sf.d[g] = at
        at += f.gt.sn.d[g]
        f.gt.sn.d[g] = 0
    }
    ints_room(f.li, at - f.li.n)
    f.li.n = at
    for g in irange(0, m) {
        let o2 = f.gt.op.d[g]
        for i in irange(f.op.bf.d[o2], f.op.bf.d[o2] + f.op.bn.d[o2]) {
            let h = f.li.d[i]
            f.li.d[f.gt.sf.d[h] + f.gt.sn.d[h]] = g
            f.gt.sn.d[h] += 1
        }
    }
}

// The first part for one instance. f.coarse = 1: too large, everything will be copied
fn fl_build(mut t: Mt, mut f: FlState, inst: int) {
    fl_clear(f)
    f.inst = inst
    f.coarse = 0
    f.big = 0
    f.npar = t.iv.npar.d[inst]
    f.closed = b2i((t.iv.flags.d[inst] & MI_CLOSED()) != 0 && !fl_off(f, FX_CLOSED()))
    let v0 = t.iv.vfirst.d[inst]
    let n = t.iv.vn.d[inst]
    for v in irange(0, n) { fl_hidden(f, t.va.kind.d[v0 + v], t.va.sc.d[v0 + v]) }
    // A read parameter that some caller hands over already belongs to the function
    if f.closed == 0 { for i in irange(0, min2(f.npar, n)) { if f.vr.k.d[i] == MK_READ() && mt_has(t, inst, MU_TAKES(), i) { f.vr.own.d[i] = 1 } } }
    if (t.iv.flags.d[inst] & MI_ONCE()) != 0 { for i in irange(0, min2(f.npar, n)) { if f.vr.k.d[i] == MK_READ() { f.vr.own.d[i] = 1 } } }
    f.vn = n
    let b0 = t.iv.bfirst.d[inst]
    f.bk.bn = t.iv.bn.d[inst]
    for b in irange(0, f.bk.bn) {
        ints_push(f.bk.first, f.op.k.n)
        let e0 = t.bl.efirst.d[b0 + b]
        for x in irange(0, t.bl.en.d[b0 + b]) { fl_event(t, f, t.ev.sorted.d[e0 + x]) }
        ints_push(f.bk.n, f.op.k.n - f.bk.first.d[b])
    }
    let s0 = t.iv.sfirst.d[inst]
    ints_fill(f.bk.sd, t.iv.sn.d[inst], 0)
    for s in irange(1, t.iv.sn.d[inst]) {
        let k = t.sc.kind.d[s0 + s]
        f.bk.sd.d[s] = f.bk.sd.d[t.sc.up.d[s0 + s]] + b2i(k == MS_LOOP() || k == MS_TASK())
    }
    for g in irange(0, f.gt.d.n) { f.gt.dep.d[g] = f.bk.sd.d[f.op.sc.d[f.gt.op.d[g]]] }
    fl_nodes(t, f)
    fl_order(t, f)
    if t.iv.en.d[inst] > 60000 || n > 20000 { f.coarse = 1 }
    if fl_room(f) == 0 { f.coarse = 1 }
    if f.coarse == 1 { return }
    fl_live(t, f)
    fl_valid(t, f)
    fl_lists(t, f)
    f.coarse = f.big
}
