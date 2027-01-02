// The memory trace: what happens to memory in a function, written down while the function is lowered. Contract: docs/flow.md
//
// The lowering walks over every function instance twice. In the first walk the functions below record events; the solver (flow.r)
// answers the decision points among them; in the second walk the same calls give the same numbers and the answers can be read.
// Nothing in the walk may depend on an answer. Until the solver has run, every answer is "deep copy into the region of the task",
// which is slow and always correct.
//
// A place is a variable and a path. An exclusive alias has a number like a variable and may be used wherever a variable is wanted,
// with paths that begin at it: the functions here replace it by the place it stands for.

// Paths, interned: the path before the last step, the last step, number of steps, number of steps to an element. Path 0 is the variable itself
struct MtPaths { up: Ints, step: Ints, depth: Ints, el: Ints, slots: i64_buf }

// Instances: first row and number of rows in the other tables. Row = number of the instance in the lowering
struct MtInst { state: Ints, name: Ints, node: Ints, flags: Ints,
                vfirst: Ints, vn: Ints, npar: Ints, res: Ints,       // variables; the first npar are the parameters; res = result or -1
                sfirst: Ints, sn: Ints,                              // scopes
                efirst: Ints, en: Ints,                              // events
                pfirst: Ints, pn: Ints,                              // decision points
                afirst: Ints, an: Ints,                              // exclusive aliases
                bfirst: Ints, bn: Ints,                              // blocks
                cfirst: Ints, cn: Ints,                              // calls
                fact: Ints }                                         // newest fact of the summary, -1 = none

struct MtVars { kind: Ints, class: Ints, sc: Ints, node: Ints, name: Ints }
struct MtScopes { kind: Ints, up: Ints, node: Ints, head: Ints }          // head = first block of the scope

// Events. op = kind + flags * 2^8 + (alias + 1 of the first place) * 2^24 + (alias + 1 of the second place) * 2^44
// a, b = variable + path * 2^32; pt = decision point or -1 (ME_EXCL: the alias, ME_CALL: the call); at = node + site * 2^32; pl = block + scope * 2^32
struct MtEvents { op: Ints, a: Ints, b: Ints, pt: Ints, at: Ints, pl: Ints, sorted: Ints }

// Decision points and their answers: what to do with the value, region, give the old memory back, region handed to a call for its result,
// 1 = mark the source as empty
struct MtPoints { kind: Ints, node: Ints, how: Ints, reg: Ints, giv: Ints, tmp: Ints, clr: Ints }

struct MtAlias { a: Ints, up: Ints, node: Ints, flags: Ints }        // place it stands for, alias it was made from + 1, node, 1 = mt_apart

// Calls: instance that is called, arguments (place, flags, alias + 1), variable that gets the result or -1, first decision point
struct MtCalls { to: Ints, first: Ints, n: Ints, res: Ints, pt: Ints, flags: Ints, a: Ints, af: Ints, ax: Ints }

// Blocks: number in the lowering, scope (-1 = never announced), first and number in ev.sorted, first and number of successors in succ (local block numbers)
struct MtBlocks { id: Ints, sc: Ints, efirst: Ints, en: Ints, sfirst: Ints, sn: Ints, succ: Ints, map: Ints, stamp: Ints, edges: Ints }

// Facts about instances (summaries): kind, parameter, path, other parameter or -1 for the result, path, flags, older fact
struct MtFacts { kind: Ints, i: Ints, p: Ints, j: Ints, q: Ints, flags: Ints, next: Ints }

struct Mt {
    iv: MtInst, va: MtVars, sc: MtScopes, pa: MtPaths, ev: MtEvents, dp: MtPoints, al: MtAlias, ca: MtCalls, bl: MtBlocks, su: MtFacts,
    inst: int, pass: int,               // instance being walked, 1 or 2
    vn: int, sn: int, pn: int, an: int, // numbers given in this walk
    here: int, up: Ints,                // current scope, the scopes around it
    blk: int,                           // current block
    site: int,                          // node of the function being built that led here, 0 = the node of the event itself
    via: int,                           // alias + 1 of the place resolved last
    marks: Ints,
    bad: int,                           // 1 = the second walk met another decision point than the first one
    lost: int                           // 1 = the trace lacks something (mt_lost)
}

// ---- constants ---------------------------------------------------------------------------------------------------------
fn ME_DEF() -> int { return 1 }        // a variable begins here
fn ME_USE() -> int { return 2 }        // memory behind the place is read
fn ME_NEW() -> int { return 3 }        // new memory for the place
fn ME_GET() -> int { return 4 }        // the first place gets the value at the second one
fn ME_WRITE() -> int { return 5 }      // the bits at the place change, or the visible part of a container gets shorter
fn ME_APPEND() -> int { return 6 }     // the container at the place grows
fn ME_SET() -> int { return 7 }        // the place gets another value; what brings it follows
fn ME_DROP() -> int { return 8 }       // the variable ends here
fn ME_EXCL() -> int { return 9 }       // an exclusive alias of the place begins
fn ME_CALL() -> int { return 10 }
fn ME_RETURN() -> int { return 11 }    // the function returns: the result and `mut` parameters are read by the caller
fn ME_FINISH() -> int { return 12 }    // the resource at the place is closed or awaited

// What a value is made of, for ME_GET and arguments
fn MV_OWN() -> int { return 1 }        // it has parts that own memory
fn MV_SEE() -> int { return 2 }        // it has views inside
fn MV_RES() -> int { return 4 }        // it has a resource: never copied. With MF_KEEP it moves, otherwise it is only used
// How it is reached
fn MF_LOOK() -> int { return 8 }       // the source owns memory, the destination becomes a view of it; MV_* describe the elements
fn MF_THRU() -> int { return 16 }      // the source place holds a view, the value is read through this view
fn MF_EACH() -> int { return 32 }      // an element that a loop visits, each element at most once
fn MF_OUT() -> int { return 64 }       // the element leaves its container here (pop, remove)
fn MF_ADDR() -> int { return 128 }     // the destination is the address of the place, not a copy of its parts
fn MF_KEEP() -> int { return 256 }     // the destination must own the value for a reason that no event shows
fn MF_BELOW() -> int { return 512 }    // ME_WRITE: something at or below the place, not known what
fn MF_MUT() -> int { return 1024 }     // argument: the place itself may be changed
fn MF_PART() -> int { return 2048 }    // only a part of what is there: a slice
fn MF_FLAT() -> int { return 4096 }    // the memory it has is one block of plain data: a text, a list of numbers
fn MF_SHORT() -> int { return 8192 }   // ME_WRITE: the container gets shorter
fn MF_RAW() -> int { return 8192 }     // ME_GET: only a bare address, which the library keeps right itself: it counts for life and home, no change breaks it
fn MF_TASK() -> int { return 16384 }   // the call runs as a task of its own
fn MF_ONLY() -> int { return 32768 }   // nothing but this part of the source variable has memory

// Kinds and classes of variables
fn MK_LOCAL() -> int { return 1 }
fn MK_TEMP() -> int { return 2 }
fn MK_READ() -> int { return 3 }       // parameter that is only read
fn MK_MUT() -> int { return 4 }        // `mut` parameter
fn MK_RESULT() -> int { return 5 }
fn MK_STATIC() -> int { return 6 }     // memory that lives as long as the program and never changes
fn MK_SHARED() -> int { return 7 }     // what a Mutex, Channel, Once or static holds; made in a scope MS_LOCK
fn MC_PLAIN() -> int { return 0 }      // only for changeable copies of elements and fields (rule C)
fn MC_VIEW() -> int { return 1 }
fn MC_OWNED() -> int { return 2 }
fn MC_RESOURCE() -> int { return 3 }

fn MS_FN() -> int { return 0 }
fn MS_LOOP() -> int { return 1 }
fn MS_REGION() -> int { return 2 }     // region { }
fn MS_TASK() -> int { return 3 }       // body of a task or of a parallel loop
fn MS_LOCK() -> int { return 4 }       // the lock of a shared value is held

// Answers: what to do with a value that goes from one place to another
fn MH_BITS() -> int { return 0 }       // copy its parts: it is shared or moved
fn MH_COPY() -> int { return 1 }       // copy the memory it owns; views inside stay what they are
fn MH_DEEP() -> int { return 2 }       // copy everything it refers to

// Regions: >= 0 a scope of the function (0 = the function itself)
fn MR_TASK() -> int { return 0 - 1 }
fn MR_STATIC() -> int { return 0 - 2 }
fn MR_D() -> int { return 0 - 3 }      // hidden parameter: where the caller wants the result
fn MR_P(i: int) -> int { return 0 - 16 - i }   // hidden parameter: the region of `mut` parameter i
fn MR_S(v: int) -> int { return 0 - 1048576 - v }      // the region inside of the shared value whose content is variable v

// Facts of a summary. i, j: parameters, -1 = the result, -2 = memory that never changes
fn MU_FRESH() -> int { return 1 }      // makes memory for the result
fn MU_NEWS() -> int { return 2 }       // makes memory for (or gives back memory of) `mut` parameter i
fn MU_WRITES() -> int { return 3 }     // changes memory at path p of i; MF_BELOW: somewhere at or below p, or gives it back
fn MU_APPENDS() -> int { return 4 }    // the container at path p of i grows, its old buffer may be given back; MF_OUT: it is not given back
fn MU_TAKES() -> int { return 5 }      // read parameter i: its memory belongs to the callee, who gave it back, handed it on or changed it
fn MU_FLOWS() -> int { return 6 }      // path q of j refers afterwards to what path p of i referred to; flags MV_*, MF_LOOK, MF_THRU, MF_BELOW;
                                       // MF_KEEP: nothing else refers to it, and a `mut` parameter does not have it any more;
                                       // MF_OUT: `mut` parameter i does not own it any more, it has got another value there
fn MU_ALLOC() -> int { return 7 }      // allocates somewhere
fn MU_OVER() -> int { return 8 }       // the region of i (-1: D) has to live as long as the region of j

fn MI_CLOSED() -> int { return 1 }     // its callers know only its type: it keeps and takes nothing
fn MI_MOVES() -> int { return 4 }      // the `copy` somebody wrote for a type: also when everything is copied it moves what it makes, otherwise it would call itself
fn MI_ONCE() -> int { return 8 }       // the body of a started task: it runs once and owns what it gets along, which lies in the region of the task
fn MI_EXTERN() -> int { return 2 }     // there is no body: the facts are given
fn MI_DYN() -> int { return 16 }       // dynamic call stub (dyn Trait / dyn fn)

// ---- creation -------------------------------------------------------------------------------------------------------------
fn mt_make() -> Mt {
    let e = 1024
    mut t = Mt {
        iv: mt_insts(), va: MtVars { kind: ints_new(e), class: ints_new(e), sc: ints_new(e), node: ints_new(e), name: ints_new(e) },
        sc: MtScopes { kind: ints_new(256), up: ints_new(256), node: ints_new(256), head: ints_new(256) },
        pa: MtPaths { up: ints_new(256), step: ints_new(256), depth: ints_new(256), el: ints_new(256), slots: i64_buf(1024) },
        ev: MtEvents { op: ints_new(e), a: ints_new(e), b: ints_new(e), pt: ints_new(e), at: ints_new(e), pl: ints_new(e), sorted: ints_new(e) },
        dp: MtPoints { kind: ints_new(e), node: ints_new(e), how: ints_new(e), reg: ints_new(e), giv: ints_new(e), tmp: ints_new(e), clr: ints_new(e) },
        al: MtAlias { a: ints_new(64), up: ints_new(64), node: ints_new(64), flags: ints_new(64) },
        ca: MtCalls { to: ints_new(256), first: ints_new(256), n: ints_new(256), res: ints_new(256), pt: ints_new(256), flags: ints_new(256), a: ints_new(256), af: ints_new(256), ax: ints_new(256) },
        bl: MtBlocks { id: ints_new(256), sc: ints_new(256), efirst: ints_new(256), en: ints_new(256), sfirst: ints_new(256), sn: ints_new(256), succ: ints_new(256), map: ints_new(256), stamp: ints_new(256), edges: ints_new(256) },
        su: MtFacts { kind: ints_new(256), i: ints_new(256), p: ints_new(256), j: ints_new(256), q: ints_new(256), flags: ints_new(256), next: ints_new(256) },
        inst: 0, pass: 1, vn: 0, sn: 0, pn: 0, an: 0, here: 0, up: ints_new(16), blk: 0, site: 0, via: 0, marks: ints_new(16), bad: 0, lost: 0
    }
    ints_push(t.pa.up, 0)
    ints_push(t.pa.step, 0)
    ints_push(t.pa.depth, 0)
    ints_push(t.pa.el, 0)
    return t
}

fn mt_insts() -> MtInst {
    let e = 256
    return MtInst { state: ints_new(e), name: ints_new(e), node: ints_new(e), flags: ints_new(e), vfirst: ints_new(e), vn: ints_new(e), npar: ints_new(e), res: ints_new(e),
                    sfirst: ints_new(e), sn: ints_new(e), efirst: ints_new(e), en: ints_new(e), pfirst: ints_new(e), pn: ints_new(e), afirst: ints_new(e), an: ints_new(e),
                    bfirst: ints_new(e), bn: ints_new(e), cfirst: ints_new(e), cn: ints_new(e), fact: ints_new(e) }
}

// Rows for all instances up to number `inst`; state 0 = nothing is known about it
fn mt_room(mut t: Mt, inst: int) {
    while t.iv.state.n <= inst {
        ints_push(t.iv.state, 0) ; ints_push(t.iv.name, 0) ; ints_push(t.iv.node, 0) ; ints_push(t.iv.flags, 0)
        ints_push(t.iv.vfirst, 0) ; ints_push(t.iv.vn, 0) ; ints_push(t.iv.npar, 0) ; ints_push(t.iv.res, 0 - 1)
        ints_push(t.iv.sfirst, 0) ; ints_push(t.iv.sn, 0) ; ints_push(t.iv.efirst, 0) ; ints_push(t.iv.en, 0)
        ints_push(t.iv.pfirst, 0) ; ints_push(t.iv.pn, 0) ; ints_push(t.iv.afirst, 0) ; ints_push(t.iv.an, 0)
        ints_push(t.iv.bfirst, 0) ; ints_push(t.iv.bn, 0) ; ints_push(t.iv.cfirst, 0) ; ints_push(t.iv.cn, 0) ; ints_push(t.iv.fact, 0 - 1)
    }
}

// ---- paths ------------------------------------------------------------------------------------------------------------------
// Steps: >= 0 a field (fields of all variants of an enum numbered through), -1 every element of a container or run, the content
// of a box, -2 something further down. Local paths keep up to 32 steps:
// a visitor through nested options and layers still has to distinguish a
// tensor's shape from its mutable buffer. Call summaries stay bounded
// independently in fl_fact. Longer paths still conservatively overlap.
fn PS_ELEM() -> int { return 0 - 1 }
fn PS_BELOW() -> int { return 0 - 2 }

fn paths_grow(mut t: MtPaths) {
    let n = len(t.slots) * 2
    mut fresh = i64_buf(n)
    mut i = 1
    while i < t.up.n {
        mut at = ((t.up.d[i] * 40503) ^ (t.step.d[i] * 9973 + 77)) & (n - 1)
        while fresh[at] != 0 { at = (at + 1) & (n - 1) }
        fresh[at] = i
        i += 1
    }
    t.slots = fresh
}

fn path_step(mut t: MtPaths, p: int, want: int) -> int {
    mut s = want
    // Below "anywhere below" there is nothing more exact
    if t.step.d[p] == PS_BELOW() { return p }
    if t.depth.d[p] >= 32 { s = PS_BELOW() }
    if t.up.n * 2 >= len(t.slots) { paths_grow(t) }
    let mask = len(t.slots) - 1
    mut at = ((p * 40503) ^ (s * 9973 + 77)) & mask
    while t.slots[at] != 0 {
        let i = t.slots[at]
        if t.up.d[i] == p && t.step.d[i] == s { return i }
        at = (at + 1) & mask
    }
    ints_push(t.up, p)
    ints_push(t.step, s)
    ints_push(t.el, t.el.d[p] + b2i(s < 0))
    let made = ints_push(t.depth, t.depth.d[p] + 1)
    t.slots[at] = made
    return made
}

// Path p continued by path q
fn path_join(mut t: MtPaths, p: int, q: int) -> int {
    if q == 0 { return p }
    if p == 0 { return q }
    return path_step(t, path_join(t, p, t.up.d[q]), t.step.d[q])
}

fn mt_field(mut t: Mt, p: int, field: int) -> int { return path_step(t.pa, p, field) }
// Anywhere at or below path p: what a function gives that got the place
fn mt_below(mut t: Mt, p: int) -> int { return path_step(t.pa, p, PS_BELOW()) }
fn mt_elem(mut t: Mt, p: int) -> int { return path_step(t.pa, p, PS_ELEM()) }

// ---- the walk over one instance ------------------------------------------------------------------------------------------------
// Between mt_begin and mt_end of one instance no other one begins. In the first walk `pass` is 1, in the second one 2
fn mt_begin(mut t: Mt, inst: int, name: int, node: int, pass: int) {
    mt_room(t, inst)
    t.inst = inst
    t.pass = pass
    t.vn = 0
    t.sn = 0
    t.pn = 0
    t.an = 0
    t.up.n = 0
    t.marks.n = 0
    t.here = 0
    t.site = 0
    t.blk = 0 - 1
    if pass == 1 {
        t.bl.edges.n = 0
        t.iv.bfirst.d[inst] = t.bl.id.n
        t.iv.cfirst.d[inst] = t.ca.to.n
        t.iv.name.d[inst] = name
        t.iv.node.d[inst] = node
        t.iv.vfirst.d[inst] = t.va.kind.n
        t.iv.sfirst.d[inst] = t.sc.kind.n
        t.iv.efirst.d[inst] = t.ev.op.n
        t.iv.pfirst.d[inst] = t.dp.kind.n
        t.iv.afirst.d[inst] = t.al.a.n
        t.iv.npar.d[inst] = 0
        t.iv.res.d[inst] = 0 - 1
    }
    mt_enter(t, MS_FN(), node)
}

// Events belong to this block of the lowering from now on. The first one after mt_begin is the entry. The block belongs to the scope that
// is current when it is met for the first time: mt_enter stands in front of the first block of a loop, mt_leave in front of the block behind it
fn mt_at(mut t: Mt, blk: int) {
    if t.pass == 2 { return }
    t.blk = mt_blk(t, blk)
    let row = t.iv.bfirst.d[t.inst] + t.blk
    if t.bl.sc.d[row] < 0 { t.bl.sc.d[row] = t.here }
    let s = t.iv.sfirst.d[t.inst] + t.here
    if t.sc.head.d[s] < 0 { t.sc.head.d[s] = t.blk }
}

// Control can go from one block to another. compiler/mtrir.r reads the edges from the RIR; only edges that the RIR does not have
// (into the body of a parallel loop and back) are given one by one
fn mt_edge(mut t: Mt, from: int, to: int) {
    if t.pass == 2 { return }
    ints_push(t.bl.edges, from)
    ints_push(t.bl.edges, to)
}

// A scope begins and ends in the order of the walk: rounds of a loop, region { }, body of a task, a lock that is held
fn mt_enter(mut t: Mt, kind: int, node: int) -> int {
    let s = t.sn
    t.sn = s + 1
    if t.pass == 1 {
        ints_push(t.sc.kind, kind)
        ints_push(t.sc.up, if s == 0 { 0 - 1 } else { t.here })
        ints_push(t.sc.node, node)
        ints_push(t.sc.head, 0 - 1)
    }
    ints_push(t.up, t.here)
    t.here = s
    return s
}
fn mt_leave(mut t: Mt) { t.here = ints_pop(t.up) }

// ---- variables --------------------------------------------------------------------------------------------------------------------
// A variable begins where it is made: its declaration is executed again in every round of a loop around it
fn mt_var(mut t: Mt, kind: int, class: int, node: int, name: int) -> int {
    let v = t.vn
    t.vn = v + 1
    if t.pass == 2 { return v }
    ints_push(t.va.kind, kind)
    ints_push(t.va.class, class)
    ints_push(t.va.sc, t.here)
    ints_push(t.va.node, node)
    ints_push(t.va.name, name)
    if kind == MK_LOCAL() || kind == MK_TEMP() { mt_event(t, ME_DEF(), v, 0, 0 - 1, node) }
    return v
}
fn mt_local(mut t: Mt, class: int, node: int, name: int) -> int { return mt_var(t, MK_LOCAL(), class, node, name) }
fn mt_temp(mut t: Mt, class: int, node: int) -> int { return mt_var(t, MK_TEMP(), class, node, 0) }

// Parameters come first and in order, one variable for each, plain ones included
fn mt_param(mut t: Mt, kind: int, class: int, node: int, name: int) -> int {
    let v = mt_var(t, kind, class, node, name)
    t.iv.npar.d[t.inst] = t.vn
    return v
}
fn mt_result(mut t: Mt, class: int, node: int) -> int {
    let v = mt_var(t, MK_RESULT(), class, node, 0)
    t.iv.res.d[t.inst] = v
    return v
}

// ---- events --------------------------------------------------------------------------------------------------------------------------
fn MT_ALIAS() -> int { return 1073741824 }      // numbers of exclusive aliases begin here

// The place behind (v, p) as one number; t.via = the alias it was reached through + 1
fn mt_place(mut t: Mt, v: int, p: int) -> int {
    t.via = 0
    if v < MT_ALIAS() { return v + (p << 32) }
    let x = v - MT_ALIAS()
    t.via = x + 1
    let a = t.al.a.d[t.iv.afirst.d[t.inst] + x]
    if p == 0 { return a }
    return (a & 4294967295) + (path_join(t.pa, a >> 32, p) << 32)
}
fn place_var(a: int) -> int { return a & 4294967295 }
fn place_path(a: int) -> int { return a >> 32 }

fn mt_row(mut t: Mt, op: int, a: int, b: int, pt: int, node: int) -> int {
    ints_push(t.ev.op, op)
    ints_push(t.ev.a, a)
    ints_push(t.ev.b, b)
    ints_push(t.ev.pt, pt)
    ints_push(t.ev.at, node + (t.site << 32))
    ints_push(t.ev.sorted, 0)
    return ints_push(t.ev.pl, t.blk + (t.here << 32))
}

fn mt_event(mut t: Mt, op: int, v: int, p: int, pt: int, node: int) {
    let a = mt_place(t, v, p)
    mt_row(t, op + (t.via << 24), a, 0, pt, node)
}

// The next decision point. The second walk compares it with the first one
fn mt_point(mut t: Mt, kind: int, node: int) -> int {
    let s = t.pn
    t.pn = s + 1
    if t.pass == 1 {
        ints_push(t.dp.kind, kind)
        ints_push(t.dp.node, node)
        ints_push(t.dp.how, MH_DEEP())
        ints_push(t.dp.reg, MR_TASK())
        ints_push(t.dp.tmp, MR_TASK())
        ints_push(t.dp.giv, 0)
        ints_push(t.dp.clr, 0)
        return s
    }
    let row = t.iv.pfirst.d[t.inst] + s
    let same = if s >= t.iv.pn.d[t.inst] { false } else { t.dp.kind.d[row] == kind && t.dp.node.d[row] == node }
    if !same {
        // The node of the first difference
        if t.bad == 0 { t.site = node }
        t.bad = 1
    }
    return s
}

// Memory behind the place is read. One event stands for several in a row
fn mt_use(mut t: Mt, v: int, p: int, node: int) {
    if t.pass == 2 { return }
    let a = mt_place(t, v, p)
    let last = t.ev.op.n - 1
    if last >= t.iv.efirst.d[t.inst] {
        if t.ev.op.d[last] == ME_USE() + (t.via << 24) && t.ev.a.d[last] == a && t.ev.pl.d[last] == t.blk + (t.here << 32) { return }
    }
    mt_row(t, ME_USE() + (t.via << 24), a, 0, 0 - 1, node)
}

// New memory for the place. Answer: the region. flags: MV_OWN the place owns it, MV_SEE the place is a view of it; mt_new leaves it to the
// class of the variable, and when the variable is a structure with both the region is good for both
fn mt_new(mut t: Mt, v: int, p: int, node: int) -> int { return mt_new_as(t, v, p, 0, node) }
fn mt_new_as(mut t: Mt, v: int, p: int, flags: int, node: int) -> int {
    let s = mt_point(t, ME_NEW(), node)
    if t.pass == 1 { mt_event(t, ME_NEW() + (flags << 8), v, p, s, node) }
    return s
}

// (v, p) gets the value at (w, q). flags: MV_* and MF_*. Answers: how, and the region of the copy.
// When (v, p) had a value before, mt_set comes first; when it is a new element, mt_append
fn mt_get(mut t: Mt, v: int, p: int, w: int, q: int, flags: int, node: int) -> int {
    let s = mt_point(t, ME_GET(), node)
    if t.pass == 1 {
        let b = mt_place(t, w, q)
        let xw = t.via
        let a = mt_place(t, v, p)
        mt_row(t, ME_GET() + (flags << 8) + (t.via << 24) + (xw << 44), a, b, s, node)
    }
    return s
}

// The bits at the place change (element of a run, field of an element). Containers that get shorter: the path of their elements
fn mt_write(mut t: Mt, v: int, p: int, flags: int, node: int) { if t.pass == 1 { mt_event(t, ME_WRITE() + (flags << 8), v, p, 0 - 1, node) } }

// The container at the place grows. Answers: region of the new buffer, may the old buffer be given back
fn mt_append(mut t: Mt, v: int, p: int, node: int) -> int {
    let s = mt_point(t, ME_APPEND(), node)
    if t.pass == 1 { mt_event(t, ME_APPEND(), v, p, s, node) }
    return s
}

// The place gets another value: mt_get, mt_new or a constant follows. Answer: is the old value given back
fn mt_set(mut t: Mt, v: int, p: int, node: int) -> int {
    let s = mt_point(t, ME_SET(), node)
    if t.pass == 1 { mt_event(t, ME_SET(), v, p, s, node) }
    return s
}

// The variable ends here (end of a round, end of a block). Answer: is its value given back
fn mt_drop(mut t: Mt, v: int, node: int) -> int {
    let s = mt_point(t, ME_DROP(), node)
    if t.pass == 1 { mt_event(t, ME_DROP(), v, 0, s, node) }
    return s
}

fn mt_return(mut t: Mt, node: int) { if t.pass == 1 { mt_row(t, ME_RETURN(), 0, 0, 0 - 1, node) } }
fn mt_finish(mut t: Mt, v: int, p: int, node: int) { if t.pass == 1 { mt_event(t, ME_FINISH(), v, p, 0 - 1, node) } }

// An exclusive alias of the place: `let p = mut x.items[i]`, `for p in mut xs`, `mut` parameters of expanded functions
fn mt_excl(mut t: Mt, w: int, q: int, node: int) -> int {
    let x = t.an
    t.an = x + 1
    if t.pass == 1 {
        let a = mt_place(t, w, q)
        ints_push(t.al.a, a)
        ints_push(t.al.up, t.via)
        ints_push(t.al.node, node)
        ints_push(t.al.flags, 0)
        mt_row(t, ME_EXCL() + (t.via << 24), a, 0, x, node)
    }
    return MT_ALIAS() + x
}

// The trace lacks something that matters, a place that can be changed and whose origin nobody knows: no answer of the solver may be used,
// the whole program is lowered with copies
fn mt_lost(mut t: Mt) { t.lost = 1 }

// The alias x does not touch what the other aliases of its group stand for: parts of one pattern, of split_at, of pair_mut. group > 0: the
// node that makes them all
fn mt_apart(mut t: Mt, x: int, group: int) { if t.pass == 1 { t.al.flags.d[t.iv.afirst.d[t.inst] + x - MT_ALIAS()] = group } }

// ---- calls of instances ----------------------------------------------------------------------------------------------------------------
// All arguments are evaluated first. Then, with nothing in between: mt_call, mt_arg for every parameter in order (plain ones: v = -1),
// mt_called. Decision points: one for each argument, one for the result. flags of an argument: MF_MUT for a place that may be
// changed, otherwise the same as for mt_get
fn mt_call(mut t: Mt, to: int) -> int {
    mt_room(t, to)
    ints_push(t.ca.to, to)
    ints_push(t.ca.first, t.ca.a.n)
    ints_push(t.ca.n, 0)
    ints_push(t.ca.res, 0 - 1)
    ints_push(t.ca.pt, 0)
    return ints_push(t.ca.flags, 0)
}

fn mt_arg(mut t: Mt, c: int, v: int, p: int, flags: int) {
    // The second walk forgets the call at once, and it may be the only one (code that runs while compiling)
    let a = if v < 0 || t.pass == 2 { 0 - 1 } else { mt_place(t, v, p) }
    ints_push(t.ca.a, a)
    ints_push(t.ca.af, flags)
    ints_push(t.ca.ax, if a < 0 { 0 } else { t.via })
    t.ca.n.d[c] += 1
}

// `res`: the variable that gets the result, -1 when the result is plain; this is its first event. flags: MV_* of the result; MF_TASK: the call
// runs as a task of its own and `res` is the variable of the task. Gives the first decision point: argument i has point + i, the result
// point + number of arguments
fn mt_called(mut t: Mt, c: int, res: int, flags: int, node: int) -> int {
    let n = t.ca.n.d[c]
    let s = mt_point(t, ME_CALL(), node)
    for i in irange(0, n) { mt_point(t, ME_CALL(), node) }
    t.ca.res.d[c] = res
    t.ca.pt.d[c] = s
    t.ca.flags.d[c] = flags
    if t.pass == 1 {
        mt_row(t, ME_CALL(), 0, 0, c, node)
    } else {
        t.ca.a.n = t.ca.first.d[c]
        t.ca.af.n = t.ca.a.n
        t.ca.ax.n = t.ca.a.n
        t.ca.to.n = c
        t.ca.first.n = c
        t.ca.n.n = c
        t.ca.res.n = c
        t.ca.pt.n = c
        t.ca.flags.n = c
    }
    return s
}

// ---- giving up a part of the walk (vector mode) ---------------------------------------------------------------------------------------------
// Everything recorded since mt_mark is forgotten by mt_cut; mt_keep forgets only the mark
fn mt_mark(mut t: Mt) {
    ints_push(t.marks, t.vn) ; ints_push(t.marks, t.sn) ; ints_push(t.marks, t.pn) ; ints_push(t.marks, t.an)
    ints_push(t.marks, t.ev.op.n) ; ints_push(t.marks, t.ca.to.n) ; ints_push(t.marks, t.ca.a.n) ; ints_push(t.marks, t.bl.edges.n)
    ints_push(t.marks, t.up.n) ; ints_push(t.marks, t.here) ; ints_push(t.marks, t.blk) ; ints_push(t.marks, t.site) ; ints_push(t.marks, t.bad)
    ints_push(t.marks, t.bl.id.n)
}
fn mt_keep(mut t: Mt) { t.marks.n -= 14 }

fn mt_cut(mut t: Mt) {
    let m = t.marks.n - 14
    t.marks.n = m
    t.vn = t.marks.d[m]
    t.sn = t.marks.d[m + 1]
    t.pn = t.marks.d[m + 2]
    t.an = t.marks.d[m + 3]
    t.up.n = t.marks.d[m + 8]
    t.here = t.marks.d[m + 9]
    t.blk = t.marks.d[m + 10]
    t.site = t.marks.d[m + 11]
    if t.pass == 2 {
        t.bad = t.marks.d[m + 12]           // the first walk has no rows for what was given up
        return
    }
    let v = t.iv.vfirst.d[t.inst] + t.vn
    t.va.kind.n = v ; t.va.class.n = v ; t.va.sc.n = v ; t.va.node.n = v ; t.va.name.n = v
    let s = t.iv.sfirst.d[t.inst] + t.sn
    t.sc.kind.n = s ; t.sc.up.n = s ; t.sc.node.n = s ; t.sc.head.n = s
    let p = t.iv.pfirst.d[t.inst] + t.pn
    t.dp.kind.n = p ; t.dp.node.n = p ; t.dp.how.n = p ; t.dp.reg.n = p ; t.dp.giv.n = p ; t.dp.tmp.n = p ; t.dp.clr.n = p
    let x = t.iv.afirst.d[t.inst] + t.an
    t.al.a.n = x ; t.al.up.n = x ; t.al.node.n = x ; t.al.flags.n = x
    let e = t.marks.d[m + 4]
    t.ev.op.n = e ; t.ev.a.n = e ; t.ev.b.n = e ; t.ev.pt.n = e ; t.ev.at.n = e ; t.ev.pl.n = e ; t.ev.sorted.n = e
    let c = t.marks.d[m + 5]
    t.ca.to.n = c ; t.ca.first.n = c ; t.ca.n.n = c ; t.ca.res.n = c ; t.ca.pt.n = c ; t.ca.flags.n = c
    let g = t.marks.d[m + 6]
    t.ca.a.n = g ; t.ca.af.n = g ; t.ca.ax.n = g
    t.bl.edges.n = t.marks.d[m + 7]
    let b = t.marks.d[m + 13]
    for i in irange(b, t.bl.id.n) { t.bl.stamp.d[t.bl.id.d[i]] = 0 - 1 }
    t.bl.id.n = b ; t.bl.sc.n = b ; t.bl.efirst.n = b ; t.bl.en.n = b ; t.bl.sfirst.n = b ; t.bl.sn.n = b
    for i in irange(t.iv.sfirst.d[t.inst], s) { if t.sc.head.d[i] >= b - t.iv.bfirst.d[t.inst] { t.sc.head.d[i] = 0 - 1 } }
}

// ---- end of a walk ------------------------------------------------------------------------------------------------------------------------------
// Number of a block of the lowering in this trace
fn mt_blk(mut t: Mt, id: int) -> int {
    while t.bl.map.n <= id {
        ints_push(t.bl.map, 0)
        ints_push(t.bl.stamp, 0 - 1)
    }
    if t.bl.stamp.d[id] == t.inst { return t.bl.map.d[id] }
    t.bl.stamp.d[id] = t.inst
    let b = t.bl.id.n - t.iv.bfirst.d[t.inst]
    t.bl.map.d[id] = b
    ints_push(t.bl.id, id)
    ints_push(t.bl.sc, 0 - 1)
    ints_push(t.bl.efirst, 0)
    ints_push(t.bl.en, 0)
    ints_push(t.bl.sfirst, 0)
    ints_push(t.bl.sn, 0)
    return b
}

// All edges are known now. First walk: 1 = there is something for the solver, 0 = the function has no memory at all and its RIR can stay.
// Second walk: 1 = it met the same decision points as the first one
fn mt_end(mut t: Mt) -> int {
    let i = t.inst
    if t.pass == 2 {
        if t.pn != t.iv.pn.d[i] { t.bad = 1 }
        return 1 - t.bad
    }
    t.iv.vn.d[i] = t.vn
    t.iv.sn.d[i] = t.sn
    t.iv.pn.d[i] = t.pn
    t.iv.an.d[i] = t.an
    t.iv.en.d[i] = t.ev.op.n - t.iv.efirst.d[i]
    t.iv.cn.d[i] = t.ca.to.n - t.iv.cfirst.d[i]
    t.iv.state.d[i] = 1
    let first = t.iv.bfirst.d[i]
    let e0 = t.iv.efirst.d[i]
    for e in irange(e0, t.ev.op.n) { t.bl.en.d[first + (t.ev.pl.d[e] & 4294967295)] += 1 }
    mut k = 0
    while k < t.bl.edges.n {
        let from = mt_blk(t, t.bl.edges.d[k])
        t.bl.edges.d[k] = from
        t.bl.edges.d[k + 1] = mt_blk(t, t.bl.edges.d[k + 1])
        t.bl.sn.d[first + from] += 1
        k += 2
    }
    t.iv.bn.d[i] = t.bl.id.n - first
    mt_sort(t, first, e0)
    for b in irange(first, t.bl.id.n) { t.bl.stamp.d[t.bl.id.d[b]] = 0 - 1 }
    if t.iv.en.d[i] == 0 { return 0 }
    return 1
}

// Events by blocks, successors by blocks
fn mt_sort(mut t: Mt, first: int, e0: int) {
    mut at = e0
    mut so = t.bl.succ.n
    for b in irange(first, t.bl.id.n) {
        t.bl.efirst.d[b] = at
        at += t.bl.en.d[b]
        t.bl.en.d[b] = 0
        t.bl.sfirst.d[b] = so
        so += t.bl.sn.d[b]
        t.bl.sn.d[b] = 0
    }
    while t.bl.succ.n < so { ints_push(t.bl.succ, 0) }
    for e in irange(e0, t.ev.op.n) {
        let x = first + (t.ev.pl.d[e] & 4294967295)
        t.ev.sorted.d[t.bl.efirst.d[x] + t.bl.en.d[x]] = e
        t.bl.en.d[x] += 1
    }
    mut k = 0
    while k < t.bl.edges.n {
        let y = first + t.bl.edges.d[k]
        t.bl.succ.d[t.bl.sfirst.d[y] + t.bl.sn.d[y]] = t.bl.edges.d[k + 1]
        t.bl.sn.d[y] += 1
        k += 2
    }
}

// ---- answers (second walk) ---------------------------------------------------------------------------------------------------------------------
// In a part that will be given up again there may be no answer: then the slow one
fn mt_ask(t: Mt, s: int) -> bool { return t.pass == 1 || s < t.iv.pn.d[t.inst] }
fn mt_how(t: Mt, s: int) -> int {                                                          // MH_*
    if !mt_ask(t, s) { return MH_DEEP() }
    return t.dp.how.d[t.iv.pfirst.d[t.inst] + s]
}
fn mt_region(t: Mt, s: int) -> int {                                                       // region of new memory, or the region it goes back to
    if !mt_ask(t, s) { return MR_TASK() }
    return t.dp.reg.d[t.iv.pfirst.d[t.inst] + s]
}
fn mt_give(t: Mt, s: int) -> bool {
    if !mt_ask(t, s) { return false }
    return t.dp.giv.d[t.iv.pfirst.d[t.inst] + s] == 1
}
// Point of a result: the region handed over as D. mt_how and mt_region then say whether the result is copied once more, and where to.
// Point of an element that leaves its container (MF_OUT) by a copy: the region its original goes back to, when mt_give says so
fn mt_region_d(t: Mt, s: int) -> int {
    if !mt_ask(t, s) { return MR_TASK() }
    return t.dp.tmp.d[t.iv.pfirst.d[t.inst] + s]
}

// Point of a get or an argument: the value was handed over, but on some paths it is still there when its variable ends or gets another value.
// After taking it the lowering marks the source as empty (capacity 0, address 0 of a box or an entry); mt_give then does nothing for it
fn mt_clear(t: Mt, s: int) -> bool {
    if !mt_ask(t, s) { return false }
    return t.dp.clr.d[t.iv.pfirst.d[t.inst] + s] == 1
}

// ---- summaries ------------------------------------------------------------------------------------------------------------------------------------
fn mt_fact(mut t: Mt, inst: int, kind: int, i: int, p: int, j: int, q: int, flags: int) -> bool {
    mut f = t.iv.fact.d[inst]
    while f >= 0 {
        if t.su.kind.d[f] == kind && t.su.i.d[f] == i && t.su.p.d[f] == p && t.su.j.d[f] == j && t.su.q.d[f] == q && t.su.flags.d[f] == flags { return false }
        f = t.su.next.d[f]
    }
    ints_push(t.su.kind, kind)
    ints_push(t.su.i, i)
    ints_push(t.su.p, p)
    ints_push(t.su.j, j)
    ints_push(t.su.q, q)
    ints_push(t.su.flags, flags)
    ints_push(t.su.next, t.iv.fact.d[inst])
    t.iv.fact.d[inst] = t.su.next.n - 1
    return true
}

// An instance without a body: foreign function, method of a `dyn Trait`, value of a `dyn fn`. Its facts follow with mt_fact
fn mt_extern(mut t: Mt, inst: int, name: int, node: int, npar: int) {
    mt_room(t, inst)
    t.iv.name.d[inst] = name
    t.iv.node.d[inst] = node
    t.iv.npar.d[inst] = npar
    t.iv.state.d[inst] = 1
    t.iv.flags.d[inst] = bor(t.iv.flags.d[inst], MI_EXTERN())
}

// Closed instances: what is called through a table, what runs as a task, what gets a part of a locked value as `mut` argument. Before the
// first walk
fn mt_closed(mut t: Mt, inst: int) {
    mt_room(t, inst)
    t.iv.flags.d[inst] = bor(t.iv.flags.d[inst], MI_CLOSED())
}

// The body of a started task, after mt_closed: its read parameters are copies that were made for it alone, in the region of the task
fn mt_once(mut t: Mt, inst: int) {
    mt_room(t, inst)
    t.iv.flags.d[inst] = bor(t.iv.flags.d[inst], MI_ONCE())
}

// The summary that follows from a type alone, for the instance that stands for a dynamic call (after mt_extern): one call for each parameter
// whose type is not plain, one with i = -1 when the result has memory. bits: MV_*. The result may have views into every parameter; what it
// owns belongs to it alone
fn mt_moves(mut t: Mt, inst: int) {
    mt_room(t, inst)
    t.iv.flags.d[inst] = bor(t.iv.flags.d[inst], MI_MOVES())
}
fn mt_open(mut t: Mt, inst: int, i: int, bits: int, is_mut: int) {
    t.iv.flags.d[inst] = bor(t.iv.flags.d[inst], MI_DYN())
    if i < 0 {
        mt_fact(t, inst, MU_FRESH(), 0, 0, 0, 0, 0)
        return
    }
    if bits != 0 { mt_fact(t, inst, MU_FLOWS(), i, 0, 0 - 1, 0, MF_BELOW() + MF_LOOK() + MV_SEE()) }
    if is_mut == 0 { return }
    mt_fact(t, inst, MU_NEWS(), i, 0, 0, 0, 0)
    mt_fact(t, inst, MU_WRITES(), i, 0, 0, 0, MF_BELOW())
}

fn mt_has(t: Mt, inst: int, kind: int, i: int) -> bool {
    mut f = t.iv.fact.d[inst]
    while f >= 0 {
        if t.su.kind.d[f] == kind && t.su.i.d[f] == i { return true }
        f = t.su.next.d[f]
    }
    return false
}

// Hidden parameters of an instance, after the solver has run: the region of the result, regions of `mut` parameters
// (a closed instance takes every one that its type permits)
fn mt_wants_d(t: Mt, inst: int) -> bool {
    if (t.iv.flags.d[inst] & (MI_CLOSED() + MI_EXTERN())) == MI_CLOSED() { return t.iv.res.d[inst] >= 0 }
    return mt_has(t, inst, MU_FRESH(), 0)
}
fn mt_wants_r(t: Mt, inst: int, i: int) -> bool {
    if (t.iv.flags.d[inst] & (MI_CLOSED() + MI_EXTERN())) == MI_CLOSED() {
        let v = t.iv.vfirst.d[inst] + i
        return i < t.iv.npar.d[inst] && t.va.kind.d[v] == MK_MUT() && t.va.class.d[v] != MC_PLAIN()
    }
    return mt_has(t, inst, MU_NEWS(), i)
}
