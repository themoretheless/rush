// Memory: what the walk tells the trace (mt.r), what it does with the answers, regions, allocation. Contract: docs/flow.md
//
// Everything that concerns memory goes through this file. A value is held by a variable of the trace; when it goes to another variable,
// into a structure, an element or a result, `mem_get` records it and gives the value back that is to be stored: the same parts, or
// those of a copy. In the first walk nothing is copied: its RIR is thrown away, or there was no memory at all.

struct Mem {
    bits: Ints, seen: Ints, stamp: int, w: Ints,    // by type: MV_* + 8
    used: Ints,                         // by scope of the trace: 1 = an answer names its region
    rec: Ints,                          // by scope: the region record + 1, 0 = none
    open: Ints,                         // scopes with a region that are open now
    frame: int,                         // bytes of the slots of this function
    dpar: int, rpar: Ints,              // hidden parameters: value of D, values of R_i + 1
    task: int,                          // the region of the running task in this function + 1, 0 = nobody asked
    phase: int,                         // 1 = first walks, 2 = the answers are there
    safe: int,                          // 1 = no answers are used: every copy is deep and goes into the region of the task
    over: int,                          // routines of a type: the region that calls hand on, -1 = none
    why: Ints,                          // the first reason for that: number of the place in the lowering, node
    lost: int,                          // 1 = a place has several origins: the answers would be wrong, everything is copied
    lent: Lent,                         // places inside of values (low_lent.r)
    early: Ints,                        // by type: 1 = its own `copy` was looked for
    wish: Ints,                         // by instance: 1 = only the solver has asked for it so far
    gone: Ints,                         // places whose value a call took: they are marked behind it
    reads: int,                         // 1 = the next holder only reads the value: a resource stays with its owner
    fresh: int,                         // the value that was read last through a bare address
    same: int,                          // did the last mem_get give the value itself, not a copy?
    turns: Ints,                        // by variable of the trace: 1 = it may get another value
    rings: RingPlan,                    // possible placement of two short channels
    outs: Ints                          // places of the `mut` parameters that go back as results
}

fn mem_new() -> Mem {
    return Mem { bits: ints_new(256), seen: ints_new(256), stamp: 0, w: ints_new(64), used: ints_new(64), rec: ints_new(64), open: ints_new(16), frame: 0,
                 dpar: 0 - 1, rpar: ints_new(8), task: 0, rings: ring_plan(), phase: 1, safe: 0, over: 0 - 1, outs: ints_new(8), turns: ints_new(256), gone: ints_new(8), lent: lent_new(), reads: 0, fresh: 0 - 1, same: 1, why: ints_new(2), lost: 0, early: ints_new(256), wish: ints_new(256) }
}

// A function begins: nothing is open; which scopes need a region of their own is in the answers
fn mem_begin(mut g: Low, x: int, pass: int) {
    g.s.me.used.n = 0
    g.s.me.rec.n = 0
    g.s.me.open.n = 0
    g.s.me.frame = 0
    lent_begin(g)
    g.s.me.dpar = 0 - 1
    g.s.me.task = 0
    g.s.me.rings = ring_plan()
    g.s.me.rpar.n = 0
    g.s.me.over = 0 - 1
    g.s.me.outs.n = 0
    g.s.me.turns.n = 0
    if pass == 1 || g.s.me.safe != 0 { return }
    let first = g.t.iv.pfirst.d[x]
    for i in irange(first, first + g.t.iv.pn.d[x]) {
        mem_named(g, g.t.dp.reg.d[i])
        mem_named(g, g.t.dp.tmp.d[i])
    }
}
fn mem_named(mut g: Low, r: int) {
    if r < 0 { return }
    upto(g.s.me.used, r + 1)
    g.s.me.used.d[r] = 1
}

// Do the answers of the solver count now?
fn mem_answers(g: Low) -> bool { return g.t.pass == 2 && g.s.me.safe == 0 }

// ---- what a type is made of ------------------------------------------------------------------------------------------------
fn mem_bits(mut f: Front, mut g: Low, ty: int) -> int {
    if ty <= TY_LAST_FIXED() { return if ty == TY_STR() { MV_SEE() } else { 0 } }
    upto(g.s.me.bits, ty + 1)
    if g.s.me.bits.d[ty] != 0 { return g.s.me.bits.d[ty] & 7 }
    g.s.me.stamp += 1
    // A type that contains itself keeps the inner values in blocks of their own
    let r = bor(bits_walk(f, g, ty, 0), if (row_of_bits(f, g, ty) & LB_BOX()) != 0 { MV_OWN() } else { 0 })
    upto(g.s.me.bits, ty + 1)
    g.s.me.bits.d[ty] = r + 8
    return r
}

fn bits_walk(mut f: Front, mut g: Low, t0: int, depth: int) -> int {
    let ty = ty_head(f.ty, t0)
    if ty <= TY_LAST_FIXED() { return if ty == TY_STR() { MV_SEE() } else { 0 } }
    upto(g.s.me.seen, ty + 1)
    if g.s.me.seen.d[ty] == g.s.me.stamp || depth > 200 { return 0 }
    g.s.me.seen.d[ty] = g.s.me.stamp
    if ty < g.s.me.bits.n { if g.s.me.bits.d[ty] != 0 { return g.s.me.bits.d[ty] & 7 } }
    let k = f.ty.kind.d[ty]
    if k == K_RUN() || k == K_MRUN() || k == K_MUT() { return MV_SEE() }
    if k == K_DFN() || k == K_DYN() { return MV_OWN() + MV_SEE() }
    if k == K_ARR() { return bits_walk(f, g, f.ty.a.d[ty], depth + 1) }
    if k != K_TUPLE() && k != K_NOM() { return 0 }
    // What stands in it belongs to the runtime or to its cell
    if lay_seal(f, ty) != 0 { return MV_RES() }
    if for_ever(f, ty) { return 0 }
    let w = g.s.me.w.n
    push_inner(f, g.s.me.w, ty)
    mut r = 0
    let own = k == K_NOM() && f.de.kind.d[f.ty.a.d[ty]] == D_STRUCT()
    let lend = if own { lends_raw(f, g, ty) } else { false }
    if has_box(f, g, ty) { r = bor(r, MV_OWN()) }
    let to = g.s.me.w.n
    for i in irange(w, to) {
        r = bor(r, bits_walk(f, g, g.s.me.w.d[i], depth + 1))
        if own { r = bor(r, bits_raw(f, g, g.s.me.w.d[i], depth + 1, lend)) }
    }
    g.s.me.w.n = w
    return r
}
// A part of a type that contains itself stands behind an address: memory of its own
fn has_box(mut f: Front, mut g: Low, ty: int) -> bool {
    let rw = row(f, g, ty)
    if !is_enum_ty(f, ty) {
        for i in irange(0, g.l.r.nf.d[rw]) { if g.l.f.box.d[g.l.r.fs.d[rw] + i] == 1 { return true } }
        return false
    }
    for v in irange(0, g.l.r.nf.d[rw]) {
        let vr = g.l.r.fs.d[rw] + v
        for j in irange(0, g.l.v.nf.d[vr]) { if g.l.f.box.d[g.l.v.fs.d[vr] + j] == 1 { return true } }
    }
    return false
}
// An address is a bare number to everybody but the structure that keeps it in a field: that owns what lies there
fn bits_raw(mut f: Front, mut g: Low, t0: int, depth: int, lend: bool) -> int {
    let ty = ty_head(f.ty, t0)
    let k = f.ty.kind.d[ty]
    if k == K_PTR() && lend { return MV_SEE() }
    if k == K_PTR() { return bor(MV_OWN(), bits_walk(f, g, f.ty.a.d[ty], depth)) }
    if k == K_NOM() && of_lang(f, ty, LANG_OPTION()) { return bits_raw(f, g, ty_arg(f, ty, 0), depth, lend) }
    if k == K_ARR() { return bits_raw(f, g, f.ty.a.d[ty], depth, lend) }
    return 0
}
// Does a structure of the library keep addresses of what belongs to somebody else? A container that owns what lies there has a `copy` of its own
fn lends_raw(mut f: Front, mut g: Low, ty: int) -> bool {
    if ty <= TY_LAST_FIXED() { return false }
    if of_lang(f, ty, LANG_LIST()) || of_lang(f, ty, LANG_STRING()) { return false }
    if !has_raw(f, g, ty) { return false }
    // Asked in the middle of other work, which keeps its type arguments in g.s.real
    let real = g.s.real
    let d = copy_impl(f, g, ty)
    g.s.real = real
    return d == 0
}

// The answers may ask for the `copy` of a container. Its instance belongs into the first walk, so that the solver knows it
fn copies_early(mut f: Front, mut g: Low) {
    let w = g.s.me.w.n
    for t in irange(TY_LAST_FIXED() + 1, g.s.me.bits.n) { if g.s.me.bits.d[t] != 0 { ints_push(g.s.me.w, t) } }
    while g.s.me.w.n > w {
        let ty = ty_head(f.ty, ints_pop(g.s.me.w))
        if ty <= TY_LAST_FIXED() { continue }
        upto(g.s.me.early, ty + 1)
        if g.s.me.early.d[ty] == 1 { continue }
        g.s.me.early.d[ty] = 1
        let k = f.ty.kind.d[ty]
        if k == K_RUN() || k == K_MRUN() || k == K_ARR() || k == K_PTR() { ints_push(g.s.me.w, f.ty.a.d[ty]) ; continue }
        if k != K_TUPLE() && k != K_NOM() { continue }
        push_inner(f, g.s.me.w, ty)
        if of_lang(f, ty, LANG_LIST()) || of_lang(f, ty, LANG_STRING()) { continue }
        let d = copy_impl(f, g, ty)
        if d == 0 { continue }
        let n = g.s.ist.d.n
        let x = inst_of(f, g, d, g.s.real, IK_FN())
        if x == n { upto(g.s.me.wish, x + 1) ; g.s.me.wish.d[x] = 1 }
    }
}
fn wished(g: Low, x: int) -> bool { if x >= g.s.me.wish.n { return false } ; return g.s.me.wish.d[x] == 1 }

// Does the trace follow values of this type?
fn traced(mut f: Front, mut g: Low, ty: int) -> bool { return mem_bits(f, g, ty) != 0 || row_of_mem(f, g, ty) == 1 }

fn mem_class(mut f: Front, mut g: Low, ty: int) -> int {
    let b = mem_bits(f, g, ty)
    if (b & MV_RES()) != 0 { return MC_RESOURCE() }
    if (b & MV_OWN()) != 0 || row_of_mem(f, g, ty) == 1 { return MC_OWNED() }
    return MC_VIEW()
}

// The answers of the solver may not be used: the whole program is lowered with copies
// For whoever looks for the reason; what the numbers mean stands at the calls of copy_all
fn say_copied(mut f: Front, g: Low) {
    if g.s.me.why.n < 2 { return }
    mut o = bytes_new(200)
    put_str(o, "note: everything is copied for this program: ") ; put_int(o, g.s.me.why.d[0]) ; put(o, 32)
    let at = f.ast.at.d[g.s.me.why.d[1]]
    put_name(o, f.nm, f.src.names.d[file_of(f, at)]) ; put(o, 58) ; put_int(o, line_of(f, at))
    put(o, 10)
    write_out(2, o)
}

fn copy_all(mut g: Low, why: int) {
    if g.s.me.lost == 0 { ints_push(g.s.me.why, why) ; ints_push(g.s.me.why, g.m.pos) }
    g.s.me.lost = 1
}

// ---- events ---------------------------------------------------------------------------------------------------------------------
fn mem_at(mut g: Low) { mt_at(g.t, g.m.cur) }

// A variable of the trace; -1 when nothing of the type has to be followed
fn mem_var(mut f: Front, mut g: Low, kind: int, ty: int, node: int, name: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let raw = lent_kind(f, g, ty) == 3
    if !traced(f, g, ty) && !raw { return 0 - 1 }
    mem_at(g)
    let x = mt_var(g.t, kind, if traced(f, g, ty) { mem_class(f, g, ty) } else { MC_VIEW() }, node, name)
    if raw { raw_mark(g, x, 1) }
    mem_turns(g, x, 0)
    return x
}
fn mem_turns(mut g: Low, x: int, how: int) { if x >= 0 { upto(g.s.me.turns, x + 1) ; g.s.me.turns.d[x] = how } }
fn mem_temp(mut f: Front, mut g: Low, ty: int, node: int) -> int { return mem_var(f, g, MK_TEMP(), ty, node, 0) }

// The result of a call: is its memory one block of plain data?
fn mem_result(mut f: Front, mut g: Low, ty: int) -> int {
    let k = f.ty.kind.d[ty]
    let fl = mem_flags(f, g, ty, 0)
    if ty == TY_STR() { return bor(fl, MF_FLAT()) }
    if k == K_RUN() || k == K_MRUN() { if mem_bits(f, g, ty_head(f.ty, f.ty.a.d[ty])) == 0 { return bor(fl, MF_FLAT()) } }
    return fl
}

// What the value is made of and how it is reached, for mt_get
fn mem_flags(mut f: Front, mut g: Low, ty: int, way: int) -> int {
    let k = f.ty.kind.d[ty]
    let run = k == K_RUN() || k == K_MRUN()
    let look = (way & MF_LOOK()) != 0
    let inner = if run { mem_bits(f, g, ty_head(f.ty, f.ty.a.d[ty])) } else { 0 }
    mut fl = way_mt(way)
    if look && (run || ty == TY_STR()) { fl += inner } else { fl += mem_bits(f, g, ty) }
    // A value that lies in a block of its own owns the block, also when it is made of numbers only
    if !look && row_of_mem(f, g, ty) == 1 { fl = bor(fl, MV_OWN()) }
    if look && inner == 0 { fl = bor(fl, MF_FLAT()) }
    if of_lang(f, ty, LANG_STRING()) { fl = bor(fl, MF_FLAT()) }
    if of_lang(f, ty, LANG_LIST()) { if mem_bits(f, g, ty_arg(f, ty, 0)) == 0 { fl = bor(fl, MF_FLAT()) } }
    return fl
}

// Value v of type ty goes to the place (x, path) of the trace. The answer is the value that has to be stored there
// A resource has one owner. Whoever gets it owns it from now on, unless it is only read there. A temporary, such as the value of an `if`, takes
// nothing: whether it is lent or handed on says the one who gets it from there
fn own_mark(mut f: Front, mut g: Low, ty: int, to: int) -> int {
    if g.s.me.reads != 0 || (mem_bits(f, g, ty) & MV_RES()) == 0 { return 0 }
    if to >= 0 && to < MT_ALIAS() { if g.t.va.kind.d[g.t.iv.vfirst.d[g.t.inst] + to] == MK_TEMP() { return 0 } }
    return MF_KEEP()
}
fn mem_get(mut f: Front, mut g: Low, x: int, path: int, v: int, ty: int, node: int) -> int {
    if x < 0 || g.dead == 1 || v == no_val() { return v }
    if ty_kind(f, ty) == K_PTR() { raw_read(g, v) }
    let who = holder(g, v)
    if who < 0 { if raw_var(g, x) == 1 { raw_mark(g, x, 2) } ; return v }
    lent_note(g, x, path, v, lent_kind(f, g, ty))
    if (is_ptr(g, ty) || !traced(f, g, ty)) && lent_kind(f, g, ty) == 3 && raw_var(g, x) != 0 { raw_loan(f, g, x, path, v, ty, node) }
    if !traced(f, g, ty) { return v }
    if is_alias(f, ty) { return v }
    mem_at(g)
    let bare = lent_kind(f, g, ty) == 3
    let s = mt_get(g.t, x, path, who, hold_path(g, v), mem_flags(f, g, ty, hold_way(g, v)) + (if bare { MF_RAW() } else { 0 }) + own_mark(f, g, ty, x), node)
    g.s.me.reads = 0
    let w = mem_answer(f, g, s, v, ty, node, x)
    g.s.me.same = b2i(w == v)
    return veil(g, w, row(f, g, ty))
}

// The first walk copies nothing and would know more about a value than the second one: its capacity, its variant, that two are the same.
// Branches would go away in one of the walks, and with them decisions. So behind a decision nothing is known about a value, in both walks;
// the optimiser takes the additions out again
fn veil(mut g: Low, v: int, rw: int) -> int {
    if g.dead == 1 || v == no_val() { return v }
    let n = lay_parts(g, rw)
    let r = val_new(g, n)
    for i in irange(0, n) {
        let p = part(g, v, i)
        // What still stands in memory says nothing by itself
        if p == 0 - 1 && lay_part_type(g, rw, i) != T_NONE() {
            // The part of a variant that the value has not: nobody knows any more which one it is, so somebody may ask
            part_set(g, r, i, undef(g, lay_part_type(g, rw, i)))
            continue
        }
        if p < 0 { part_set(g, r, i, p) ; continue }
        let q = real(g, p)
        let t = g.m.ins.ty[q]
        part_set(g, r, i, if t == T_I64() || t == T_I32() { emit(g.m, O_ADD(), t, q, real(g, kst(g, t, 0)), 0 - 1, 0, 0) } else { q })
    }
    hold_as(g, r, v)
    src_set(g, r, src_of(g, v))
    return r
}

// The answer for value v at point s. A value that has to be marked as gone, though nobody knows its place, is copied instead
fn how_moved(mut f: Front, mut g: Low, s: int, v: int, ty: int) -> int {
    let how = mt_how(g.t, s)
    if how != MH_BITS() || !mt_clear(g.t, s) || (mem_bits(f, g, ty) & MV_OWN()) == 0 { return how }
    let p = src_of(g, v)
    return if p > 0 && (g.s.pl.fl.d[p] & MF_RO()) == 0 { MH_BITS() } else { MH_COPY() }
}
// What place p owned has gone: its containers have capacity 0, so nobody gives their memory back a second time
// The same for the variant that is there
fn variants_clear(mut f: Front, mut g: Low, p: int, r: int) {
    let done = join_open(g, 0)
    for i in irange(0, g.l.r.nf.d[r]) {
        let vr = g.l.r.fs.d[r] + i
        if g.l.v.nf.d[vr] > 0 && g.dead == 0 {
            let yes = join_open(g, 0)
            let next = join_open(g, 0)
            edge_pair(g, is_variant(g, p, i), yes, next)
            join_close(g, yes)
            let q = place_variant(g, p, i)
            for k in irange(0, g.l.v.nf.d[vr]) { src_clear(f, g, part_place(f, g, q, k)) }
            edge_to(g, done, no_val())
            join_close(g, next)
        }
    }
    edge_to(g, done, no_val())
    join_close(g, done)
}
fn src_clear(mut f: Front, mut g: Low, p: int) {
    if g.dead == 1 || p <= 0 { return }
    let ty = g.s.pl.ty.d[p]
    let res = (mem_bits(f, g, ty) & MV_RES()) != 0
    if !res && (mem_bits(f, g, ty) & MV_OWN()) == 0 { return }
    // A resource that went to another owner: entry 0, see res_one
    if res && lay_seal(f, ty) == SB_ENTRY() { place_put(g, p, val1(g, num(g, 0))) ; return }
    if res && lay_seal(f, ty) != 0 { return }
    if of_lang(f, ty, LANG_LIST()) || of_lang(f, ty, LANG_STRING()) {
        place_put(g, part_place(f, g, p, 2), val1(g, num(g, 0)))
        // Its end walks over the elements
        if res { place_put(g, part_place(f, g, p, 1), val1(g, num(g, 0))) }
        return
    }
    if res && f.ty.kind.d[ty] == K_ARR() {
        let e = run_elem(f, ty)
        let v = run_seen(f, g, p)
        let c = count_open(g, num(g, 0), part(g, v, 1), g.w.n)
        src_clear(f, g, place_elem(g, part(g, v, 0), count_at(g, c), row(f, g, e), e, 0))
        count_close(g, c)
        return
    }
    if f.ty.kind.d[ty] == K_DFN() || f.ty.kind.d[ty] == K_DYN() {
        place_put(g, p, val2(g, place_part(g, p, 0), num(g, 0)))
        return
    }
    let r = row(f, g, ty)
    if res && (g.l.r.kind.d[r] == LK_ENUM() || g.l.r.kind.d[r] == LK_NICHE() || g.l.r.kind.d[r] == LK_SHARED() || g.l.r.kind.d[r] == LK_MENUM()) { variants_clear(f, g, p, r) ; return }
    if g.l.r.kind.d[r] != LK_STRUCT() || has_raw(f, g, ty) { return }
    for i in irange(0, g.l.r.nf.d[r]) { if g.l.f.box.d[g.l.r.fs.d[r] + i] == 0 { src_clear(f, g, part_place(f, g, p, i)) } }
}

// x = the variable that gets the value
fn mem_answer(mut f: Front, mut g: Low, s: int, v: int, ty: int, node: int, x: int) -> int {
    if g.t.pass == 1 { return v }
    // A written `copy` moves what it makes; what it copies it copies with mem.copy_to
    let how = if g.s.me.safe == 2 { MH_BITS() } else if g.s.me.safe == 1 { MH_DEEP() } else { how_moved(f, g, s, v, ty) }
    // What is moved into a region that lives longer. A view lives shorter than what it sees, so there the resource stays
    if (mem_bits(f, g, ty) & MV_RES()) != 0 && g.s.me.safe == 0 && goes_out(g, mt_region_d(g.t, s), mt_region(g.t, s)) { res_all(f, g, v, ty, RD_MOVE(), region_for(g, mt_region(g.t, s), x)) }
    if how == MH_BITS() { if g.s.me.safe == 0 && mt_clear(g.t, s) { src_clear(f, g, src_of(g, v)) } ; return v }
    return copy_value(f, g, v, ty, how, region_for(g, mt_region(g.t, s), x), node)
}

// `mut [T]` and `mut T` are second names: they stay what they stand for, whoever holds them
fn is_alias(f: Front, ty: int) -> bool { return f.ty.kind.d[ty] == K_MRUN() || f.ty.kind.d[ty] == K_MUT() }

// v becomes the content of a new variable: the value as that variable holds it
fn mem_let(mut f: Front, mut g: Low, v: int, ty: int, kind: int, node: int, name: int) -> int {
    // An address that nobody changes stays what it is, whoever holds it
    if g.dead == 1 || v == no_val() || is_alias(f, ty) || ty_kind(f, ty) == K_PTR() { return v }
    if holder(g, v) < 0 && kind != MK_LOCAL() { return v }
    let x = mem_var(f, g, kind, ty, node, name)
    if x < 0 { return v }
    return mem_own(f, g, x, 0, v, ty, node)
}

// v as the variable x holds it from now on
fn mem_own(mut f: Front, mut g: Low, x: int, path: int, v: int, ty: int, node: int) -> int {
    g.s.me.same = 1
    let w = mem_get(f, g, x, path, v, ty, node)
    let r = val_part(g, w, 0, lay_parts(g, row(f, g, ty)))
    hold_set(g, r, x, path, if g.s.me.same == 1 { way_keep(hold_way(g, v)) } else { 0 })
    return r
}

// A value that is used only after something else was evaluated, which may change what it refers to
fn mem_snap(mut f: Front, mut g: Low, v: int, ty: int, node: int) -> int {
    if g.dead == 1 || v == no_val() { return v }
    let who = holder(g, v)
    if who < 0 { return v }
    // A resource in a variable that never gets another value is the same later: a second name for it would be in the way when it is handed on
    if who < MT_ALIAS() && has_entry(f, g, ty, 0) {
        let k = g.t.va.kind.d[g.t.iv.vfirst.d[g.t.inst] + who]
        let turns = if who < g.s.me.turns.n { g.s.me.turns.d[who] } else { 0 }
        if turns == 0 && (k == MK_LOCAL() || k == MK_TEMP() || k == MK_READ()) { return v }
    }
    g.s.me.reads = 1
    let r = mem_let(f, g, v, ty, MK_TEMP(), node, 0)
    g.s.me.reads = 0
    return r
}
// The same for a value that leaves a block whose variables end now
fn mem_out(mut f: Front, mut g: Low, v: int, ty: int, node: int) -> int {
    if g.dead == 1 || v == no_val() || holder(g, v) < 0 { return v }
    return mem_let(f, g, v, ty, MK_TEMP(), node, 0)
}

// Memory behind a value is read here
fn mem_use(mut g: Low, v: int, node: int) {
    if g.dead == 1 || v == no_val() { return }
    let who = holder(g, v)
    if who < 0 { return }
    mem_at(g)
    mt_use(g.t, who, hold_path(g, v), node)
}
fn mem_use_place(mut g: Low, p: int, node: int) {
    let who = g.s.pl.who.d[p]
    if g.dead == 1 || who < 0 { return }
    mem_at(g)
    mt_use(g.t, who, g.s.pl.path.d[p], node)
}
fn mem_write(mut g: Low, p: int, flags: int, node: int) {
    let who = g.s.pl.who.d[p]
    if g.dead == 1 || who < 0 { return }
    // Through a bare address the library says itself when elements have changed (mem.touch)
    mem_at(g)
    mt_write(g.t, who, g.s.pl.path.d[p], flags, node)
}

// The path of the elements behind the parts of a run, list or array whose value has this holder
fn elems_path(mut g: Low, who: int, path: int) -> int { if who < 0 { return 0 } ; return mt_elem(g.t, path) }

// ---- regions -----------------------------------------------------------------------------------------------------------------------
fn REGION_SIZE() -> int { return 48 }

// Address of the record of a region the trace has a number for
fn region_part(mut g: Low, r: int) -> int {
    if g.s.me.over >= 0 { return g.s.me.over }
    if g.s.me.safe != 0 { return region_task(g) }
    if r >= 0 {
        let q = scope_rec(g, r)
        if q >= 0 { return q }
    }
    if r == MR_D() && g.s.me.dpar >= 0 { return g.s.me.dpar }
    if r <= MR_S(0) {
        let k = share_of(g, MR_S(0) - r)
        if k >= 0 { return g.s.ext.shares.reg.d[k] }
    }
    if r <= MR_P(0) {
        let i = MR_P(0) - r
        if i < g.s.me.rpar.n { if g.s.me.rpar.d[i] > 0 { return g.s.me.rpar.d[i] - 1 } }
    }
    return region_task(g)
}

// The region of the task that runs, or of its piece of a parallel loop: every function asks at most once, behind its parameters
fn region_task(mut g: Low) -> int {
    if g.s.me.task != 0 { return g.s.me.task - 1 }
    let pos = g.m.pos
    g.m.pos = 0
    let v = ins_free(g.m, O_CALLX(), T_I64(), 0, 0, 0 - 1, name_of_str(g.m.names, "rt_region_own"), A_READS() + A_TOTAL() + A_KEEPS())
    g.m.pos = pos
    let entry = g.m.fun.first[g.m.curfn]
    mut at = 0 - 1
    mut x = g.m.blk.first[entry]
    while x >= 0 {
        if g.m.ins.op[x] == O_PARAM() { at = x }
        x = g.m.ins.nx[x]
    }
    if at < 0 { at = g.ro.last }
    if at >= 0 { ins_link_after(g.m, v, at) }
    else if g.m.blk.first[entry] < 0 { ins_link_last(g.m, v, entry) }
    else { ins_link_before(g.m, v, g.m.blk.first[entry]) }
    g.s.me.task = v + 1
    return v
}

fn scope_rec(mut g: Low, s: int) -> int {
    if s >= g.s.me.rec.n { return 0 - 1 }
    return g.s.me.rec.d[s] - 1
}

// A scope of the trace begins: rounds of a loop, region { }, body of a task
fn scope_open(mut g: Low, kind: int, node: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    mem_at(g)
    let s = mt_enter(g.t, kind, node)
    region_begin(g, s)
    return s
}

fn region_begin(mut g: Low, s: int) {
    if g.t.pass == 1 || s >= g.s.me.used.n { return }
    if g.s.me.used.d[s] == 0 { return }
    let r = slot_new(g, REGION_SIZE(), 16)
    while g.s.me.rec.n <= s { ints_push(g.s.me.rec, 0) }
    g.s.me.rec.d[s] = r + 1
    ints_push(g.s.me.open, s)
    let z = num(g, 0)
    for i in irange(0, 6) { put_store(g, r, 0 - 1, 8 * i, M_I64(), z) }
}

// The scope is left for good by the text; the ways out of it have freed its region
fn scope_close(mut g: Low, s: int) {
    if s < 0 { return }
    mt_leave(g.t)
    if g.s.me.open.n > 0 { if g.s.me.open.d[g.s.me.open.n - 1] == s { g.s.me.open.n -= 1 } }
}

// How many regions are open: noted by everything that control can jump to
fn scope_level(g: Low) -> int { return g.s.me.open.n }

// On the way out to a place where only `level` regions are open
fn scopes_free(mut g: Low, level: int) {
    if g.dead == 1 { return }
    mut i = g.s.me.open.n
    while i > level {
        i -= 1
        region_end(g, g.s.me.rec.d[g.s.me.open.d[i]] - 1, "rt_region_free")
    }
}

// The end of a round: what the round made is not needed any more
fn scope_again(mut g: Low, s: int) {
    if g.dead == 1 || s < 0 { return }
    if s < g.s.me.rec.n { if g.s.me.rec.d[s] != 0 { region_end(g, g.s.me.rec.d[s] - 1, "rt_region_reset") } }
}

// A region that never took a chunk needs no call
fn region_end(mut g: Low, r: int, routine: str) {
    let used = put_load(g, T_I64(), r, 0 - 1, 16, M_I64())
    let done = join_open(g, 0)
    let some = join_open(g, 0)
    edge_pair(g, icmp(g, C_NE(), T_I64(), used, num(g, 0)), some, done)
    join_close(g, some)
    rt_call1(g, routine, r)
    edge_to(g, done, no_val())
    join_close(g, done)
}

// ---- routines of the runtime ----------------------------------------------------------------------------------------------------------
fn rt_call1(mut g: Low, routine: str, a: int) {
    if g.dead == 1 { return }
    let at = ints_push(g.m.pool, real(g, a))
    emit(g.m, O_CALLX(), T_NONE(), at, 1, 0 - 1, name_of_str(g.m.names, routine), 0)
}
fn rt_call2(mut g: Low, routine: str, a: int, b: int) {
    if g.dead == 1 { return }
    let x = real(g, a)
    let y = real(g, b)
    let at = ints_push(g.m.pool, x)
    ints_push(g.m.pool, y)
    emit(g.m, O_CALLX(), T_NONE(), at, 2, 0 - 1, name_of_str(g.m.names, routine), 0)
}
fn rt_call3(mut g: Low, routine: str, rty: int, a: int, b: int, c: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    let y = real(g, b)
    let z = real(g, c)
    let at = ints_push(g.m.pool, x)
    ints_push(g.m.pool, y)
    ints_push(g.m.pool, z)
    return emit(g.m, O_CALLX(), rty, at, 3, 0 - 1, name_of_str(g.m.names, routine), 0)
}

// ---- allocation -------------------------------------------------------------------------------------------------------------------------
// Bytes from the region whose record is at `reg`; the size is not negative and below 2^47
fn mem_alloc(mut f: Front, mut g: Low, reg: int, bytes: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let n = real(g, bytes)
    let size = if is_kst(g, n) { num(g, max2(16, lay_up(cval(g, n), 16))) } else { iop(g, O_AND(), T_I64(), iop(g, O_ADD(), T_I64(), n, num(g, 15)), num(g, 0 - 16)) }
    let r = real(g, reg)
    let from = put_load(g, T_I64(), r, 0 - 1, 0, M_I64())
    let end = put_load(g, T_I64(), r, 0 - 1, 8, M_I64())
    let to = iop(g, O_ADD(), T_I64(), from, size)
    let done = join_open(g, row(f, g, TY_INT()))
    let slow = join_open(g, 0)
    let fast = join_open(g, 0)
    // Below the end and not at it: 0 bytes of a region without memory would have the address 0, which means None for a text that may be missing
    edge_pair(g, icmp(g, C_ULT(), T_I64(), to, end), fast, slow)
    join_close(g, fast)
    put_store(g, r, 0 - 1, 0, M_I64(), to)
    edge_to(g, done, val1(g, from))
    join_close(g, slow)
    let more = rt_call3(g, "rt_region_more", T_I64(), r, size, num(g, 16))
    edge_to(g, done, val1(g, more))
    return part(g, join_close(g, done), 0)
}

// n elements of `size` bytes each; a count from the program was tested by mem_count
fn mem_array(mut f: Front, mut g: Low, reg: int, n: int, size: int) -> int { return mem_alloc(f, g, reg, iop(g, O_MUL(), T_I64(), n, num(g, size))) }

// A count that the program gives: one comparison covers negative counts, the product and the size of the machine
fn mem_count(mut f: Front, mut g: Low, n: int, size: int, node: int) {
    if g.dead == 1 { return }
    // No run has more than 2^47 elements, also when they have no size: the proofs rely on it
    let most = (1 << 47) / max2(size, 1)
    let c = real(g, n)
    if is_kst(g, c) { if cval(g, c) >= 0 && cval(g, c) <= most { return } }
    if !chk_wanted(f, g, node, K_MEMORY()) { return }
    must(g, icmp(g, C_ULE(), T_I64(), c, num(g, most)), site_at(f, g, K_MEMORY(), node))
}
fn K_MEMORY() -> int { return 13 }

// The block of a value that lives in memory and is made here; x = the variable of the trace that owns it.
// In the region of the present scope it is a slot of the frame, as long as the frame stays small
fn mem_block(mut f: Front, mut g: Low, x: int, path: int, size: int, align: int, node: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    // Nobody follows this value (lends_out). A slot has one place for all rounds of a loop, and the value may go from one round to the next
    if x < 0 && g.t.here > 0 { return mem_alloc(f, g, region_task(g), num(g, size)) }
    // A region may return this block through rt_region_give even if its
    // storage was promoted to a slot. Reserve its full allocation unit.
    if x < 0 { return slot_new(g, max2(lay_up(size, 16), 16), max2(align, 16)) }
    mem_at(g)
    let s = mt_new(g.t, x, path, node)
    if g.t.pass == 1 { return slot_new(g, 8, 8) }
    let r = mt_region(g.t, s)
    if g.s.me.safe == 0 && r >= 0 && r == g.t.here && g.s.me.frame + size <= 65536 - 4096 && size <= 32768 {
        g.s.me.frame += lay_up(size, 16)
        return slot_new(g, max2(lay_up(size, 16), 16), max2(align, 16))
    }
    return mem_alloc(f, g, region_for(g, r, x), num(g, size))
}

// ---- copies ---------------------------------------------------------------------------------------------------------------------------------
// A copy of value v; how = MH_COPY (what it owns) or MH_DEEP (everything it refers to), into the region at `reg`
fn copy_value(mut f: Front, mut g: Low, v: int, ty: int, how: int, reg: int, node: int) -> int {
    if g.dead == 1 || v == no_val() || !traced(f, g, ty) || is_alias(f, ty) || lay_seal(f, ty) != 0 { return v }
    let rw = row(f, g, ty)
    let look = (hold_way(g, v) & MF_LOOK()) != 0
    if !look && how == MH_COPY() && (mem_bits(f, g, ty) & MV_OWN()) == 0 && g.l.r.mem.d[rw] == 0 { return v }
    let n = lay_parts(g, rw)
    let k = f.ty.kind.d[ty]
    if ty == TY_STR() { return val2(g, copy_bytes(f, g, reg, part(g, v, 0), part(g, v, 1)), part(g, v, 1)) }
    if k == K_RUN() || k == K_MRUN() || of_lang(f, ty, LANG_LIST()) || of_lang(f, ty, LANG_STRING()) {
        let e = if k == K_RUN() || k == K_MRUN() { ty_head(f.ty, f.ty.a.d[ty]) } else if of_lang(f, ty, LANG_LIST()) { ty_head(f.ty, ty_arg(f, ty, 0)) } else { TY_U8() }
        let inner = mem_bits(f, g, e) & (if how == MH_COPY() { MV_OWN() } else { MV_OWN() + MV_SEE() })
        let r = val_new(g, n)
        let len = part(g, v, 1)
        let size = row_of_size(f, g, e)
        mut p = 0
        if inner == 0 { p = copy_bytes(f, g, reg, part(g, v, 0), iop(g, O_MUL(), T_I64(), len, num(g, size))) }
        else { p = copy_run(f, g, e, how, reg, part(g, v, 0), len, node) }
        part_set(g, r, 0, p)
        part_set(g, r, 1, len)
        if n == 3 { part_set(g, r, 2, len) }
        return r
    }
    if k == K_TUPLE() || k == K_NOM() && f.de.kind.d[f.ty.a.d[ty]] == D_STRUCT() && copy_impl(f, g, ty) == 0 {
        if g.l.r.mem.d[rw] == 0 { return copy_fields(f, g, v, rw, how, reg, node) }
    }
    if k == K_FN() { return v }
    if k == K_DFN() || k == K_DYN() { return dyn_copied(f, g, v, how, reg) }
    return copy_far(f, g, v, ty, how, reg)
}

// Bytes [from, from + n) once more
fn copy_bytes(mut f: Front, mut g: Low, reg: int, from: int, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let c = real(g, n)
    if is_kst(g, c) { if cval(g, c) == 0 { return from } }
    let to = mem_alloc(f, g, reg, c)
    if g.dead == 0 { emit(g.m, O_MCOPY(), T_NONE(), to, real(g, from), c, 0, 0) }
    return to
}

fn copy_fields(mut f: Front, mut g: Low, v: int, rw: int, how: int, reg: int, node: int) -> int {
    let n = lay_parts(g, rw)
    let r = val_new(g, n)
    for i in irange(0, g.l.r.nf.d[rw]) {
        let fld = g.l.r.fs.d[rw] + i
        let at = g.l.f.part.d[fld]
        let t = g.l.f.ty.d[fld]
        if g.l.f.box.d[fld] != 0 {
            let q = val1(g, part(g, v, at))
            part_set(g, r, at, copy_box(f, g, t, how, reg, part(g, q, 0)))
        } else {
            let m = lay_parts(g, row(f, g, t))
            let w = copy_value(f, g, val_part_as(g, v, at, m), t, how, reg, node)
            val_put(g, r, at, w, m)
        }
    }
    return r
}
fn val_part_as(mut g: Low, v: int, at: int, n: int) -> int {
    let r = val_part(g, v, at, n)
    hold_set(g, r, holder(g, v), hold_path(g, v), 0)
    return r
}

// Everything else is done by a routine of the type: copy$(to, from, region), from memory to memory
fn copy_far(mut f: Front, mut g: Low, v: int, ty: int, how: int, reg: int) -> int {
    let rw = row(f, g, ty)
    let size = g.l.r.size.d[rw]
    let to = slot_new(g, max2(size, 8), 16)
    if g.l.r.mem.d[rw] == 1 {
        let block = mem_alloc(f, g, reg, num(g, size))
        copy_call(f, g, ty, how, block, part(g, v, 0), reg)
        return val1(g, block)
    }
    let from = slot_new(g, max2(size, 8), 16)
    place_put(g, place_at(g, from, 0 - 1, 0, 0, rw, ty), v)
    copy_call(f, g, ty, how, to, from, reg)
    let p = place_at(g, to, 0 - 1, 0, 0, rw, ty)
    let r = place_read(g, p)
    // Read now: the slots may be used again in the next round
    for i in irange(0, lay_parts(g, rw)) { part_set(g, r, i, real(g, part(g, r, i))) }
    return r
}
fn copy_box(mut f: Front, mut g: Low, ty: int, how: int, reg: int, from: int) -> int {
    let to = mem_alloc(f, g, reg, num(g, row_of_size(f, g, ty)))
    copy_call(f, g, ty, how, to, from, reg)
    return to
}

// The routine that copies a value (or, runs = 1, elements one after the other) of type ty
fn copy_name(mut f: Front, mut g: Low, ty: int, how: int, runs: int) -> int {
    return inst_named(f, g, 0, ty * 2 + b2i(how == MH_DEEP()), if runs == 1 { IK_COPYRUN() } else { IK_COPY() })
}

fn copy_call(mut f: Front, mut g: Low, ty: int, how: int, to: int, from: int, reg: int) {
    if g.dead == 1 { return }
    if (mem_bits(f, g, ty) & (if how == MH_COPY() { MV_OWN() } else { MV_OWN() + MV_SEE() })) == 0 {
        bytes_copy(g, to, from, row_of_size(f, g, ty))
        return
    }
    let x = real(g, to)
    let y = real(g, from)
    let z = real(g, reg)
    let at = ints_push(g.m.pool, x)
    ints_push(g.m.pool, y)
    ints_push(g.m.pool, z)
    emit(g.m, O_CALL(), T_NONE(), at, 3, 0 - 1, copy_name(f, g, ty, how, 0), 0)
}

// n elements from `from` on, each copied: copy_run$(from, n, region) -> address
fn copy_run(mut f: Front, mut g: Low, e: int, how: int, reg: int, from: int, n: int, node: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let c = real(g, n)
    if is_kst(g, c) { if cval(g, c) == 0 { return from } }
    let x = real(g, from)
    let at = ints_push(g.m.pool, x)
    ints_push(g.m.pool, c)
    ints_push(g.m.pool, real(g, reg))
    return emit(g.m, O_CALL(), T_I64(), at, 3, 0 - 1, copy_name(f, g, e, how, 1), 0)
}

// The written implementation of Copy, which containers with raw memory have: its function, 0 = part by part
fn copy_impl(mut f: Front, mut g: Low, ty: int) -> int {
    if !has_raw(f, g, ty) { return 0 }
    let d = trait_member(f, g, LANG_COPY(), "copy", tl_one(f.ty, ty))
    if d <= 0 { return 0 }
    return if f.de.kind.d[f.de.own.d[d]] == D_TRAIT() { 0 } else { d }
}

// Does a structure of the library keep addresses itself?
fn has_raw(mut f: Front, mut g: Low, ty: int) -> bool {
    if f.ty.kind.d[ty] != K_NOM() { return false }
    let d = f.ty.a.d[ty]
    if f.de.kind.d[d] != D_STRUCT() { return false }
    // The early search for Copy implementations also sees templates.
    // Pointer fields are known from the signature, but a Shape<s> in
    // the same structure does not yet have a layout.
    if (f.ty.flags.d[ty] & TF_PAR()) != 0 {
        sig(f, d)
        for i in irange(0, info(f, d, I_NFIELDS())) {
            let field = field_type(f, ty, d, field_rec(f, d, i))
            if f.ty.kind.d[ty_head(f.ty, field)] == K_PTR() { return true }
        }
        return false
    }
    let rw = row(f, g, ty)
    for i in irange(0, g.l.r.nf.d[rw]) { if f.ty.kind.d[g.l.f.ty.d[g.l.r.fs.d[rw] + i]] == K_PTR() { return true } }
    return false
}

// ---- giving back ----------------------------------------------------------------------------------------------------------------------------
// The memory that v, a value of type ty, owns goes back to its region. What this leaves out goes when the region ends
fn give_back(mut f: Front, mut g: Low, v: int, ty: int, reg: int) {
    // Every resource inside ends here, once; what follows is memory only
    if (mem_bits(f, g, ty) & MV_RES()) != 0 { res_all(f, g, v, ty, RD_END(), reg) }
    give_parts(f, g, v, ty, reg, 0, g.m.ins.n + 256)
}

// deep: how many lists stand around the value. A type may contain itself, and its code stands here once for each depth: four of them, what
// lies deeper is left to the region. `limit` caps total instructions emitted for one value so wide recursive structs cannot explode
fn give_parts(mut f: Front, mut g: Low, v: int, ty: int, reg: int, deep: int, limit: int) {
    if g.dead == 1 || v == no_val() || g.m.ins.n >= limit || (mem_bits(f, g, ty) & MV_OWN()) == 0 { return }
    let r = row(f, g, ty)
    if f.ty.kind.d[ty] == K_DFN() || f.ty.kind.d[ty] == K_DYN() { dyn_give(f, g, v, reg) ; return }
    if of_lang(f, ty, LANG_LIST()) || of_lang(f, ty, LANG_STRING()) {
        let e = run_elem(f, ty)
        let size = row_of_size(f, g, e)
        // Capacity 0: a constant, or nothing at all
        let done = join_open(g, 0)
        let some = join_open(g, 0)
        edge_pair(g, icmp(g, C_NE(), T_I64(), part(g, v, 2), num(g, 0)), some, done)
        join_close(g, some)
        if (mem_bits(f, g, e) & MV_OWN()) != 0 && g.dead == 0 && deep < 4 && g.m.ins.n < limit {
            let c = count_open(g, num(g, 0), part(g, v, 1), g.w.n)
            let q = place_elem(g, part(g, v, 0), count_at(g, c), row(f, g, e), e, 0)
            give_parts(f, g, place_read(g, q), e, reg, deep + 1, limit)
            count_close(g, c)
        }
        region_give(g, reg, part(g, v, 0), iop(g, O_MUL(), T_I64(), part(g, v, 2), num(g, size)))
        edge_to(g, done, no_val())
        join_close(g, done)
        return
    }
    if g.l.r.kind.d[r] != LK_STRUCT() || has_raw(f, g, ty) { return }
    let p = place_val(g, v, r, ty)
    for i in irange(0, g.l.r.nf.d[r]) {
        if g.l.f.box.d[g.l.r.fs.d[r] + i] == 0 && g.m.ins.n < limit { give_parts(f, g, place_read(g, part_place(f, g, p, i)), g.l.f.ty.d[g.l.r.fs.d[r] + i], reg, deep, limit) }
    }
}
fn region_give(mut g: Low, reg: int, p: int, bytes: int) {
    let z = iop(g, O_AND(), T_I64(), iop(g, O_ADD(), T_I64(), bytes, num(g, 15)), num(g, 0 - 16))
    if g.dead == 0 { rt_call3(g, "rt_region_give", T_NONE(), reg, p, z) }
}
