// The optimiser: RIR in, better RIR out. This file has the driver and what all passes share.

struct Opt {
    g: Cfg,                             // of the function at work
    uses: Ints,                         // value to the number of its uses, never too small
    seen: Ints, bseen: Ints, stamp: int, // value and block to the last stamp they got
    work: Ints, list: Ints, roots: Ints, // scratch lists
    fp: i64_buf,                        // operands for the floating point unit
    dat_of: Ints,                       // name to data + 1
    at: int,                            // new instructions go in front of this one
    changed: int,                       // counts every change
    fresh: int,                         // function whose graph is in g + 1, 0 = none
    known: Ints,                        // pass to the value of `changed` + 1 when it last looked at the function
    check: int,                         // 1 = verify after every pass
    left: int, last: int,               // passes that may still run, the last one that did
    early: Ints, hasty: bool,           // see "moments"; hasty = some access of the module may be executed early
    gv: Gvn, pr: Promo, fl: FlowWork, dead: Dead, ft: FactWork, cg: CallGraph, su: SumWork, cl: Classes,
    vg: Cfg, vseen: Ints,               // for the verifier
    slp: SlpWork, fields: FieldWork,
    time: Ints                          // value to the time when it is ready, see late_sums; -1 between two calls
}

fn opt_new() -> Opt {
    return Opt {
        g: cfg_new(), uses: ints_new(4096), seen: ints_new(4096), bseen: ints_new(256), stamp: 0,
        work: ints_new(1024), list: ints_new(1024), roots: ints_new(8), fp: i64_buf(8), dat_of: ints_new(256),
        at: 0, changed: 0, fresh: 0, known: ints_new(OPT_PASSES()), check: 0, left: 1 << 62, last: 0, early: ints_new(256), hasty: false,
        gv: gvn_new(), pr: promo_new(), fl: flow_new(), dead: dead_new(), ft: ft_new(), cg: calls_new(),
        su: loop_sums_new(), cl: classes_new(), vg: cfg_new(), vseen: ints_new(64),
        slp: slp_new(), fields: fd_new(), time: ints_new(64)
    }
}

// Makes the list at least n long, new elements equal to x
fn ints_to(mut v: Ints, n: int, x: int) {
    if v.n >= n { return }
    ints_room(v, n - v.n)
    mut i = v.n
    while i < n {
        v.d[i] = x
        i += 1
    }
    v.n = n
}

fn opt_room(mut o: Opt, m: Ir) {
    ints_to(o.uses, m.ins.n, 0)
    ints_to(o.seen, m.ins.n, 0)
    ints_to(o.bseen, m.blk.n, 0)
}

fn next_stamp(mut o: Opt) -> int {
    o.stamp += 1
    return o.stamp
}

// ---- moments ------------------------------------------------------------------------------------
// An access marked nt is valid as soon as its operands have their values (ir.md), and passes execute it
// early. A value that takes the place of a phi, a load or a result, or of anything because of what a
// branch in front of it says, may be known sooner than the old one was: before that branch. Then the
// promise is gone for all accesses that compute their address from it. early = 1: this value was
// replaced like that, or computed from one that was.
fn known_early(mut o: Opt, m: Ir, v: int) {
    if !o.hasty { return }
    ints_to(o.early, m.ins.n, 0)
    o.early.d[v] = 1
}

// The value that stands for v now
fn settled(mut m: Ir, mut o: Opt, v: int) -> int {
    if o.hasty && v >= 0 {
        ints_to(o.early, m.ins.n, 0)
        // resolve() makes the way from v short, so every value on it learns now what is ahead
        mut p = v
        while m.ins.fwd[p] != p {
            mut q = p
            while o.early.d[q] == 0 && m.ins.fwd[q] != q { q = m.ins.fwd[q] }
            o.early.d[p] = o.early.d[q]
            p = m.ins.fwd[p]
        }
    }
    return resolve(m, v)
}

// Uses of v name the values that stand there now
fn settle(mut m: Ir, mut o: Opt, v: int) {
    if !o.hasty {
        let n = plain_uses(m, v)
        if n > 3 {
            resolve_uses(m, v)
            return
        }
        if n > 0 { m.ins.a[v] = settled_quick(m, m.ins.a[v]) }
        if n > 1 { m.ins.b[v] = settled_quick(m, m.ins.b[v]) }
        if n > 2 { m.ins.c[v] = settled_quick(m, m.ins.c[v]) }
        return
    }
    let op = m.ins.op[v]
    let access = is_access(op)
    let n = n_uses(m, v)
    mut sooner = false
    mut i = 0
    while i < n {
        let u = use_at(m, v, i)
        if u >= 0 {
            set_use(m, v, i, settled(m, o, u))
            if o.early.d[u] == 1 && (i < 2 || !access) { sooner = true }
        }
        i += 1
    }
    if sooner { is_sooner(m, o, v) }
}

fn settled_quick(mut m: Ir, v: int) -> int {
    if v < 0 { return v }
    return if m.ins.fwd[v] == v { v } else { resolve(m, v) }
}

// Something that v computes with is known sooner than when the promises were made
fn is_sooner(mut m: Ir, mut o: Opt, v: int) {
    let op = m.ins.op[v]
    if is_access(op) {
        m.ins.k[v] = m.ins.k[v] & (MF_NT() ^ (0 - 1))
    } else if op != O_PHI() && (m.ops.flags[op] & 30) == 0 {
        known_early(o, m, v)
    }
}

// After a walk in the order of the dominator tree that settled every use on its way: only a phi may name
// a value that was replaced later
fn settle_phis(mut m: Ir, mut o: Opt) {
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 && m.ins.op[max2(v, 0)] == O_PHI() {
            settle(m, o, v)
            v = m.ins.nx[v]
        }
        i += 1
    }
}

fn settle_all(mut m: Ir, mut o: Opt) {
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            settle(m, o, v)
            v = m.ins.nx[v]
        }
        i += 1
    }
}

fn is_access(op: int) -> bool { return op == O_LOAD() || op == O_STORE() }

fn find_hasty(m: Ir, mut o: Opt) {
    o.hasty = false
    mut v = 0
    while v < m.ins.n {
        if is_access(m.ins.op[v]) { if (m.ins.k[v] & MF_NT()) != 0 { o.hasty = true } }
        v += 1
    }
}

// Data with this name, or -1
fn dat_find(m: Ir, o: Opt, name: int) -> int {
    if name >= o.dat_of.n { return 0 - 1 }
    return o.dat_of.d[name] - 1
}

fn dat_index(mut o: Opt, m: Ir) {
    ints_fill(o.dat_of, m.names.start.n, 0)
    mut i = 0
    while i < m.dat.name.n {
        o.dat_of.d[m.dat.name.d[i]] = i + 1
        i += 1
    }
}

// What is known about a call: its own attributes and those of the function it names
fn call_attr(m: Ir, v: int) -> int {
    let own = m.ins.k[v] & 511
    if m.ins.op[v] != O_CALL() { return own }
    let f = fun_find(m, m.ins.x[v])
    if f < 0 { return own }
    return bor(own, m.fun.attr[f] & (A_PURE() + A_READS() + A_NORET() + A_COLD() + A_TOTAL()))
}

fn op_is_call(op: int) -> bool { return op == O_CALL() || op == O_CALLP() || op == O_CALLX() }

// Can the instruction go when nobody uses its result?
fn removable(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    // The results of a call through an address tell the types of those behind them
    if op == O_PROJ() && m.ins.op[m.ins.a[v]] == O_CALLP() { return false }
    if (m.ops.flags[op] & 2) == 0 { return true }
    if !op_is_call(op) { return false }
    let a = call_attr(m, v)
    return (a & 3) != 0 && (a & A_TOTAL()) != 0
}

// The number of operands when they stand in a, b, c (some may be missing, -1), else 4
fn plain_uses(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if op == O_LOAD() { return 2 }
    if op == O_STORE() { return 3 }
    return m.ops.shape[op]
}

// Adds `by` to the counts of what v uses
fn uses_add(m: Ir, mut o: Opt, v: int, by: int) {
    mut n = plain_uses(m, v)
    if n > 3 {
        n = n_uses(m, v)
        mut i = 0
        while i < n {
            let u = use_at(m, v, i)
            if u >= 0 { o.uses.d[u] += by }
            i += 1
        }
        return
    }
    if n > 0 { if m.ins.a[v] >= 0 { o.uses.d[m.ins.a[v]] += by } }
    if n > 1 { if m.ins.b[v] >= 0 { o.uses.d[m.ins.b[v]] += by } }
    if n > 2 { if m.ins.c[v] >= 0 { o.uses.d[m.ins.c[v]] += by } }
}

// Counts the uses of all values of the function; the number of its instructions
fn count_uses(mut m: Ir, mut o: Opt) -> int {
    opt_room(o, m)
    mut total = 0
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            o.uses.d[v] = 0
            total += 1
            v = m.ins.nx[v]
        }
        i += 1
    }
    i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            uses_add(m, o, v, 1)
            v = m.ins.nx[v]
        }
        i += 1
    }
    return total
}

// Removes what no result, no effect and no check needs
fn dce(mut m: Ir, mut o: Opt) -> bool {
    opt_room(o, m)
    let s = next_stamp(o)
    o.work.n = 0
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            if !removable(m, v) {
                o.seen.d[v] = s
                ints_push(o.work, v)
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    while o.work.n > 0 {
        let v = ints_pop(o.work)
        let n = n_uses(m, v)
        mut j = 0
        while j < n {
            let u = use_at(m, v, j)
            if u >= 0 {
                if o.seen.d[u] != s {
                    o.seen.d[u] = s
                    ints_push(o.work, u)
                }
            }
            j += 1
        }
    }
    let before = o.changed
    i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            let next = m.ins.nx[v]
            if o.seen.d[v] != s {
                ins_remove(m, v)
                o.changed += 1
            }
            v = next
        }
        i += 1
    }
    return o.changed != before
}

// The pairs of every phi in the order of the predecessors: pair i belongs to pred_at(g, b, i).
// All passes may rely on it while o.g is up to date.
fn phi_order(mut m: Ir, mut o: Opt) {
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        mut v = m.blk.first[b]
        while v >= 0 && m.ins.op[v] == O_PHI() {
            phi_order_one(m, o, b, v)
            v = m.ins.nx[v]
        }
        i += 1
    }
}

fn phi_order_one(mut m: Ir, mut o: Opt, b: int, v: int) {
    let n = m.ins.b[v]
    let at = m.ins.a[v]
    mut i = 0
    while i < n && m.pool.d[at + 2 * i] == pred_at(o.g, b, i) { i += 1 }
    if i == n { return }
    // The value of each predecessor; two edges from one block carry the same
    ints_to(o.bseen, m.blk.n, 0)
    ints_to(o.fl.value, m.blk.n, 0)
    i = 0
    while i < n {
        o.fl.value.d[m.pool.d[at + 2 * i]] = m.pool.d[at + 2 * i + 1]
        i += 1
    }
    i = 0
    while i < n {
        let p = pred_at(o.g, b, i)
        m.pool.d[at + 2 * i] = p
        m.pool.d[at + 2 * i + 1] = o.fl.value.d[p]
        i += 1
    }
}

// Order, predecessors, dominators, loops, and phis in the order of the predecessors
fn rebuild(mut m: Ir, mut o: Opt, f: int) {
    cfg_build(o.g, m, f)
    phi_order(m, o)
}

// ---- passes ----------------------------------------------------------------------------------------
fn P_CLEAN() -> int { return 1 }
fn P_PROMOTE() -> int { return 2 }
fn P_GVN() -> int { return 3 }
fn P_DCE() -> int { return 4 }
fn P_THREAD() -> int { return 5 }
fn P_FLATTEN() -> int { return 6 }
fn P_SWITCHES() -> int { return 7 }
fn P_SELECT() -> int { return 8 }
fn P_STORES() -> int { return 9 }
fn P_RETURNS() -> int { return 10 }
fn P_LAYOUT() -> int { return 11 }
fn P_SINK() -> int { return 12 }
fn P_FACTS() -> int { return 13 }
fn P_CALLS() -> int { return 14 }       // calls of the function itself at the end become loops
fn P_INLINE() -> int { return 15 }
fn P_MUST() -> int { return 16 }        // inlining that was asked for
fn P_LOOPS() -> int { return 17 }
fn P_VECTORS() -> int { return 18 }
fn P_BITS() -> int { return 21 }        // what only changes bits that nobody wants is left out (opt_bits.r)
fn P_FITS() -> int { return 20 }        // arms with checked steps become selections (opt_fits.r)
fn P_SUMS() -> int { return 19 }
fn P_LATE() -> int { return 22 }        // what may only be done when nothing follows (opt_late.r)
fn P_FREE() -> int { return 24 }        // stores into free places are done without a question (opt_late.r)
fn P_WORDS() -> int { return 23 }       // four bytes from a table become one write (opt_late.r)
fn P_SLP() -> int { return 25 }         // 2-lane f64x2 / 4-lane f32x4 SLP vectorisation (opt_slp.r)
fn P_FIELDS() -> int { return 26 }      // x, y, z of a point in registers become vectors, slow operations go in twos (opt_fields.r)
fn P_DEEP() -> int { return 27 }        // a function in place of its own calls, a few levels (opt_inline.r)
fn P_AHEAD() -> int { return 28 }       // a round takes the next one along when it knows its way (opt_ahead.r)

fn OPT_PASSES() -> int { return 38 }
fn P_COMPACT() -> int { return 37 }     // private words passed into a task (opt_compact.r)
fn P_ROWS() -> int { return 36 }        // selected matrix rows (opt_rows.r)
fn P_DIGEST() -> int { return 35 }      // standard compression functions (opt_digest.r)
fn P_COLD_RECORDS() -> int { return 34 } // records needed by address on a cold path (opt_cold.r)
fn P_MAPPED() -> int { return 33 }     // repeated vector maps (opt_mapped.r)
fn P_BRANCH_GROUP() -> int { return 32 } // bottom levels of recursive builders (opt_branches.r)
fn P_RESERVE() -> int { return 31 }    // list growth in total counted loops (opt_reserve.r)
fn P_SNAPSHOTS() -> int { return 30 }  // private read-only copies (opt_snapshot.r)
fn P_CARRIED() -> int { return 29 }     // functions that share a field in registers come together (opt_carry.r)

fn pass_name(id: int) -> str {
    if id == P_CLEAN() { return "clean" }
    if id == P_COLD_RECORDS() { return "cold-records" }
    if id == P_COMPACT() { return "compact" }
    if id == P_ROWS() { return "rows" }
    if id == P_DIGEST() { return "digest" }
    if id == P_MAPPED() { return "mapped" }
    if id == P_BRANCH_GROUP() { return "branches" }
    if id == P_RESERVE() { return "reserve" }
    if id == P_SNAPSHOTS() { return "snapshots" }
    if id == P_PROMOTE() { return "promote" }
    if id == P_GVN() { return "gvn" }
    if id == P_DCE() { return "dce" }
    if id == P_THREAD() { return "thread" }
    if id == P_FLATTEN() { return "flatten" }
    if id == P_SWITCHES() { return "switches" }
    if id == P_SELECT() { return "select" }
    if id == P_STORES() { return "stores" }
    if id == P_RETURNS() { return "returns" }
    if id == P_LAYOUT() { return "layout" }
    if id == P_SINK() { return "sink" }
    if id == P_FACTS() { return "facts" }
    if id == P_CALLS() { return "calls" }
    if id == P_INLINE() || id == P_MUST() || id == P_CARRIED() { return "inline" }
    if id == P_LOOPS() { return "loops" }
    if id == P_VECTORS() { return "vectors" }
    if id == P_SUMS() { return "sums" }
    if id == P_FITS() { return "fits" }
    if id == P_BITS() { return "bits" }
    if id == P_LATE() { return "late" }
    if id == P_WORDS() { return "words" }
    if id == P_FREE() { return "free" }
    if id == P_SLP() { return "slp" }
    if id == P_FIELDS() { return "fields" }
    if id == P_DEEP() { return "deep" }
    if id == P_AHEAD() { return "ahead" }
    return "none"
}

// Runs one pass over function f; the graph is built anew when an earlier pass has changed it
fn pass(mut m: Ir, mut o: Opt, f: int, id: int) -> bool {
    if m.bad != 0 || o.left == 0 { return false }
    // A pass that has already looked at this state of the function finds nothing new
    if o.known.d[id] == o.changed + 1 { return false }
    o.left -= 1
    o.last = id
    // These find the order of the blocks themselves, which forgets the rest of the graph
    let own = id == P_CLEAN() || id == P_LAYOUT()
    if o.fresh != f + 1 && !own {
        rebuild(m, o, f)
        o.fresh = f + 1
    }
    let any = pass_do(m, o, f, id)
    if any { o.changed += 1 }
    o.known.d[id] = o.changed + 1
    let keeps = id == P_GVN() || id == P_DCE() || id == P_PROMOTE() || id == P_STORES() || id == P_FACTS() || id == P_SINK() || id == P_SUMS() || id == P_BITS()
    let cut = id == P_GVN() && o.gv.split == 1
    if own || cut || (any && !keeps) || id == P_LOOPS() || id == P_VECTORS() { o.fresh = 0 }
    if o.check != 0 { pass_check(m, o, f) }
    return any
}

fn pass_do(mut m: Ir, mut o: Opt, f: int, id: int) -> bool {
    if id == P_ROWS() { return sampled_products(m, o) }
    if id == P_DIGEST() { return digest_block(m, o, f) }
    if id == P_CLEAN() { return clean(m, o, f) }
    if id == P_COLD_RECORDS() { return cold_records(m, o, f) }
    if id == P_MAPPED() { return cache_mapped(m, o, f) }
    if id == P_BRANCH_GROUP() { return branch_group(m, o, f) }
    if id == P_RESERVE() { return reserve_pushes(m, o) }
    if id == P_SNAPSHOTS() { return read_copies(m, o, f) }
    if id == P_PROMOTE() { return promote(m, o) }
    if id == P_GVN() { return gvn(m, o, f) }
    if id == P_DCE() { return dce(m, o) }
    if id == P_THREAD() { return thread(m, o, f) }
    if id == P_FLATTEN() { return fl_flatten(m, o) }
    if id == P_SWITCHES() { return switches(m, o) }
    if id == P_SELECT() { return if_convert(m, o) }
    if id == P_STORES() { return dead_stores(m, o) }
    if id == P_RETURNS() { return returns(m, o, f) }
    if id == P_FACTS() { return facts(m, o) }
    if id == P_CALLS() { return tail_loop(m, o, f) }
    if id == P_INLINE() || id == P_MUST() { return inline_calls(m, o, f, b2i(id == P_INLINE())) }
    if id == P_CARRIED() { return inline_calls(m, o, f, 2) }
    if id == P_LOOPS() { return loop_opt(m, o.g, f) }
    if id == P_VECTORS() { return vec_opt(m, o.g, f) }
    if id == P_SINK() { return sink(m, o) }
    if id == P_SUMS() { return sums(m, o) }
    if id == P_FITS() { return fits(m, o) }
    if id == P_BITS() { return wanted_bits(m, o) }
    if id == P_LATE() { return late(m, o) }
    if id == P_WORDS() { return early_words(m, o) }
    if id == P_FREE() { return late_stores(m, o) }
    if id == P_SLP() { return opt_slp(m, o, f) }
    if id == P_FIELDS() { return opt_fields(m, o, f) }
    if id == P_DEEP() { return deepen(m, o, f) }
    if id == P_AHEAD() { return ahead(m, o) }
    if id == P_LAYOUT() { layout(m, o, f) }
    return true
}

// Every pass has to leave a module that the verifier accepts
fn pass_check(mut m: Ir, mut o: Opt, f: int) {
    if m.bad != 0 { return }
    ints_fill(o.vseen, m.ins.n, 0)
    verify_fun(m, o.vg, f, o.vseen)
    if m.bad != 0 {
        put_str(m.msg, " (after the pass ")
        put_str(m.msg, pass_name(o.last))
        put_str(m.msg, ")")
    }
}

// ---- driver --------------------------------------------------------------------------------------
// Order of the work: functions bottom up over the calls, each one tidied, filled with the bodies of
// its callees, tidied again; then what callers and callees know of each other; then the passes for
// loops, which want finished bodies; then what brings the code closer to the machine.

fn opt_tidy(mut m: Ir, mut o: Opt, f: int) {
    pass(m, o, f, P_CLEAN())
    pass(m, o, f, P_PROMOTE())
    pass(m, o, f, P_GVN())
    pass(m, o, f, P_DCE())
}

// Everything for scalar code, once
fn opt_scalar(mut m: Ir, mut o: Opt, f: int) {
    pass(m, o, f, P_CLEAN())
    if pass(m, o, f, P_THREAD()) { opt_tidy(m, o, f) }
    if pass(m, o, f, P_FACTS()) {
        pass(m, o, f, P_GVN())
        pass(m, o, f, P_DCE())
        pass(m, o, f, P_CLEAN())
    }
    if pass(m, o, f, P_FLATTEN()) { pass(m, o, f, P_CLEAN()) }
    if pass(m, o, f, P_SWITCHES()) { pass(m, o, f, P_CLEAN()) }
    pass(m, o, f, P_SELECT())
    pass(m, o, f, P_BITS())
    opt_tidy(m, o, f)
    pass(m, o, f, P_STORES())
    pass(m, o, f, P_DCE())
}

// First visit, callees are finished
fn opt_first(mut m: Ir, mut o: Opt, f: int, level: int) {
    if level == 0 {
        if pass(m, o, f, P_MUST()) { pass(m, o, f, P_CLEAN()) }
        return
    }
    opt_tidy(m, o, f)
    if is_cold(m, f) {
        // It runs rarely: what its author wants expanded, and tidy code. Its loops, calls and jumps stay as they are
        weigh(m, o, f)
        if pass(m, o, f, P_MUST()) { opt_tidy(m, o, f) }
        pass(m, o, f, P_CLEAN())
        opt_judge(m, o, f)
        return
    }
    weigh(m, o, f)
    if pass(m, o, f, P_DEEP()) { opt_tidy(m, o, f) } else { if pass(m, o, f, P_CALLS()) { opt_tidy(m, o, f) } }
    weigh(m, o, f)
    if pass(m, o, f, P_INLINE()) { opt_tidy(m, o, f) }
    opt_scalar(m, o, f)
    if pass(m, o, f, P_COLD_RECORDS()) { opt_tidy(m, o, f) }
    if m.grows.n > 0 && pass(m, o, f, P_RESERVE()) { opt_tidy(m, o, f) }
    if pass(m, o, f, P_SNAPSHOTS()) { opt_tidy(m, o, f) }
    if pass(m, o, f, P_WORDS()) { opt_tidy(m, o, f) }
    if m.apple_kernels && m.products.n > 0 && pass(m, o, f, P_ROWS()) { opt_tidy(m, o, f) }
    if m.apple_kernels && m.fun.nparams[f] == 2 && m.fun.nrets[f] == 0 { pass(m, o, f, P_DIGEST()) }
    opt_judge(m, o, f)
}

// Size and promises of a finished function
fn opt_judge(mut m: Ir, mut o: Opt, f: int) {
    if m.bad != 0 { return }
    rebuild(m, o, f)
    o.fresh = f + 1
    weigh(m, o, f)
    o.cg.mine.d[f] = at_body(m, o, f)
    if !has_return(m, o) { m.fun.attr[f] = bor(m.fun.attr[f], A_NORET()) }
}

// Last visit: loops, then the shape the back ends like
fn is_cold(m: Ir, f: int) -> bool { return (m.fun.attr[f] & A_COLD()) != 0 }

fn opt_last(mut m: Ir, mut o: Opt, f: int) {
    if is_cold(m, f) { pass(m, o, f, P_LAYOUT()) ; return }
    // After inlining so callers need not carry the expanded stores.
    if o.cg.loops.d[f] != 0 && m.fun.nrets[f] >= 2 && pass(m, o, f, P_BRANCH_GROUP()) {
        opt_tidy(m, o, f)
        opt_scalar(m, o, f)
    }
    // PLACE FOR LOOPS: opt_loop.r. The code is in its simplest scalar form here
    if pass(m, o, f, P_LOOPS()) {
        opt_tidy(m, o, f)
        opt_scalar(m, o, f)
    }
    // PLACE FOR VECTORS: opt_vec.r. Nothing behind it may undo the shape of vector loops
    if pass(m, o, f, P_VECTORS()) {
        opt_tidy(m, o, f)
        if pass(m, o, f, P_MAPPED()) { opt_tidy(m, o, f) }
    }
    if pass(m, o, f, P_SLP()) { opt_tidy(m, o, f) }
    if pass(m, o, f, P_FIELDS()) { opt_tidy(m, o, f) }
    if pass(m, o, f, P_SUMS()) { pass(m, o, f, P_DCE()) }
    if pass(m, o, f, P_AHEAD()) { opt_tidy(m, o, f) }
    if pass(m, o, f, P_FITS()) { opt_tidy(m, o, f) }
    pass(m, o, f, P_SINK())
    if pass(m, o, f, P_RETURNS()) {
        pass(m, o, f, P_CLEAN())
        pass(m, o, f, P_GVN())
        pass(m, o, f, P_DCE())
    }
    // The blocks have their last shape behind the layout
    if has_free(m, o) { pass(m, o, f, P_LAYOUT()) }
    mut turns = 0
    while turns < 16 {
        if !pass(m, o, f, P_FREE()) { break }
        turns += 1
    }
    if pass(m, o, f, P_LATE()) { if m.ops.flags[O_NO_RECORDS()] != 0 { pass(m, o, f, P_DCE()) } }
    pass(m, o, f, P_LAYOUT())
}

// Functions that o.cg.redo marks, callees first; carried: because of fields that travel with the calls
fn opt_again(mut m: Ir, mut o: Opt, carried: bool) {
    mut i = 0
    while i < o.cg.order.n {
        let f = o.cg.order.d[i]
        if o.cg.redo.d[f] == 1 {
            o.fresh = 0
            ints_fill(o.known, OPT_PASSES(), 0)
            opt_tidy(m, o, f)
            if carried { if pass(m, o, f, P_CARRIED()) { opt_tidy(m, o, f) } }
            opt_scalar(m, o, f)
            opt_judge(m, o, f)
        }
        i += 1
    }
    drop_unused(m, o)
}

fn opt_run(mut m: Ir, mut o: Opt, level: int) {
    dat_index(o, m)
    find_hasty(m, o)
    drop_unused(m, o)
    cg_build(m, o)
    let n = m.fun.n
    ints_fill(o.cg.size, n, 0)
    ints_fill(o.cg.room, n, 0)
    ints_fill(o.cg.keen, n, 0)
    ints_fill(o.cg.mine, n, 0)
    mut i = 0
    while i < o.cg.order.n {
        let first = i
        let group = o.cg.scc.d[o.cg.order.d[i]]
        while i < o.cg.order.n && o.cg.scc.d[o.cg.order.d[min2(i, o.cg.order.n - 1)]] == group {
            ints_fill(o.known, OPT_PASSES(), 0)
            opt_first(m, o, o.cg.order.d[i], level)
            i += 1
        }
        if level > 0 { at_group(m, o, first, i) }
    }
    drop_unused(m, o)
    if level == 0 || m.bad != 0 { return }
    if o.left > 0 { if signatures(m, o) { opt_again(m, o, false) } }
    if o.left > 0 { if carry(m, o) { opt_again(m, o, true) } }
    if m.spawns.n > 0 && m.grows.n > 0 && o.left > 0 { compact_captures(m, o) }
    i = 0
    while i < o.cg.order.n {
        ints_fill(o.known, OPT_PASSES(), 0)
        if m.fun.first[o.cg.order.d[i]] >= 0 { opt_last(m, o, o.cg.order.d[i]) }
        i += 1
    }
    drop_unused(m, o)
}

// level 0: only what has to be done, 1: everything
fn optimise(mut m: Ir, level: int) {
    mut o = opt_new()
    opt_run(m, o, level)
}
