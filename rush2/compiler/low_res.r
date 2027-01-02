// Values that exist once: resources, the shared kinds, `static`. Language: spec 3.2, 5.3; contracts: docs/system.md 5, docs/flow.md, docs/runtime.md
//
// Each of them is one part, an address, so it moves like a number and is never copied:
//
//   @resource struct    the entry of the runtime: the field stands at offset 0; the region of its home closes what is still open
//   Mutex               a cell: 80 bytes of the runtime (lock, region of the content at +32), then the content
//   Atomic              a cell of 8 bytes: the number as its register holds it, so that it can be changed at once
//
// In the layout such a structure has one field behind an address (lay.r: SB_*). Cells live as long as the task that made them. What a Mutex
// holds lies in the region inside of the cell, whoever puts it there: everything that goes in or comes out is copied.

fn SHARED_HEAD() -> int { return 80 }
fn SHARED_REGION() -> int { return 32 }
fn ENTRY_BYTES() -> int { return 48 }

struct Shares { v: Ints, reg: Ints }        // contents under a lock: variable of the trace, its region
fn shares_new() -> Shares { return Shares { v: ints_new(8), reg: ints_new(8) } }
fn shares_begin(mut g: Low) { g.s.ext.shares.v.n = 0 ; g.s.ext.shares.reg.n = 0 }


// Memory for the variable x of the trace: region r of the answers. Without answers x still tells whether it is the content of a cell
fn region_for(mut g: Low, r: int, x: int) -> int {
    // Without an answer (MR_TASK) the content of a shared value still grows in its own region
    if (g.s.me.safe == 1 || r == MR_TASK()) && x >= 0 {
        let k = share_of(g, x)
        if k >= 0 { return g.s.ext.shares.reg.d[k] }
    }
    return region_part(g, r)
}
// The same for what place p owns. A place behind an address of which nobody knows here whose it is (a parameter, one of several) may lie in a
// region that lives longer than the variable with the address: its memory comes from the region of the task
fn region_place(mut g: Low, r: int, p: int) -> int {
    let who = g.s.pl.who.d[p]
    if who >= 0 && (g.s.pl.way.d[p] & MF_THRU()) != 0 { if raw_var(g, lent_base(g, who, g.s.pl.path.d[p]) & 4294967295) >= 3 {
        // Bit 1 of its field `total`: what comes back may be memory of another region
        let own = region_task(g)
        put_store(g, own, 0 - 1, 32, M_I64(), iop(g, O_OR(), T_I64(), put_load(g, T_I64(), own, 0 - 1, 32, M_I64()), num(g, 2)))
        return own
    } }
    return region_for(g, r, who)
}
// y is a second name for x: when that is the content of a shared value, what grows through y grows in the region of this value too
fn share_name(mut g: Low, y: int, x: int) -> int {
    let k = share_of(g, x)
    if k >= 0 {
        ints_push(g.s.ext.shares.v, y)
        ints_push(g.s.ext.shares.reg, g.s.ext.shares.reg.d[k])
    }
    return y
}
fn share_of(g: Low, x: int) -> int {
    mut k = g.s.ext.shares.v.n - 1
    while k >= 0 {
        if g.s.ext.shares.v.d[k] == x { return k }
        k -= 1
    }
    return 0 - 1
}

// ---- making one ------------------------------------------------------------------------------------------------------------------------
// The value v of type ty becomes the only field of the structure at p
fn seal_field(mut f: Front, mut g: Low, p: int, seal: int, v: int, ty: int, n: int) {
    let b = if seal == SB_ENTRY() { entry_new(f, g, p, v, ty, n) } else if seal == SB_NUMBER() { atomic_new(f, g, v, ty) } else { mutex_new(f, g, v, ty, n) }
    if g.dead == 1 { return }
    if g.s.pl.k.d[p] == PW_MEM() { put_store(g, g.s.pl.a.d[p], g.s.pl.b.d[p], g.s.pl.c.d[p], M_I64() + g.s.pl.fl.d[p], b) } else { g.vp.d[g.s.pl.a.d[p]] = b }
}

fn entry_new(mut f: Front, mut g: Low, p: int, v: int, ty: int, n: int) -> int {
    let d = f.ty.a.d[g.s.pl.ty.d[p]]
    let text = routine_of(f, d)
    let close = name_of(g.m.names, f.src.lits.d, f.ast.a.d[text], f.ast.b.d[text])
    let x = g.s.pl.who.d[p]
    mut reg = 0 - 1
    if x >= 0 {
        mem_at(g)
        let s = mt_new(g.t, x, g.s.pl.path.d[p], n)
        reg = if mem_answers(g) { region_for(g, mt_region(g.t, s), x) } else { region_for(g, MR_TASK(), x) }
    } else { reg = region_task(g) }
    let value = widen(g, ty, part(g, v, 0))
    return rt_call3(g, "rt_region_close", T_I64(), reg, addr_of(g, close), value)
}

fn mutex_new(mut f: Front, mut g: Low, v: int, ty: int, n: int) -> int {
    let r = row(f, g, ty)
    let b = mem_alloc(f, g, region_task(g), num(g, SHARED_HEAD() + max2(g.l.r.size.d[r], 8)))
    if g.dead == 1 { return b }
    emit(g.m, O_MFILL(), T_NONE(), b, num(g, 0), num(g, SHARED_HEAD()), 0, 0)
    // The region belongs to no task
    put_store(g, b, 0 - 1, SHARED_REGION() + 32, M_I64(), num(g, 1))
    content_put(f, g, b, v, ty, n)
    return b
}
fn content_at(mut f: Front, mut g: Low, cell: int, ty: int, x: int) -> int {
    let q = place_at(g, cell, 0 - 1, SHARED_HEAD(), 0, row(f, g, ty), ty)
    place_hold(g, q, x, 0, 0)
    return q
}
// Ordinary data is copied. As for a spawn, a resource moves to the
// cell: record the take for rule M and retire just the old place after
// the entries have been handed over. Otherwise its scope closes them.
fn content_put(mut f: Front, mut g: Low, cell: int, v: int, ty: int, n: int) {
    if g.dead == 1 || v == no_val() { return }
    mem_use(g, v, n)
    let take = has_entry(f, g, ty, 0)
    if take && holder(g, v) >= 0 {
        mem_at(g)
        let to = mt_temp(g.t, MC_RESOURCE(), n)
        mt_get(g.t, to, 0, holder(g, v), hold_path(g, v), bor(mem_flags(f, g, ty, hold_way(g, v)), MF_KEEP()), n)
    }
    let reg = iop(g, O_ADD(), T_I64(), cell, num(g, SHARED_REGION()))
    let q = content_at(f, g, cell, ty, 0 - 1)
    if place_mem(g, q) {
        copy_call(f, g, ty, MH_DEEP(), place_addr(g, q), part(g, v, 0), reg)
        if take { res_call(f, g, place_addr(g, q), ty, RD_HAND(), reg) }
    } else {
        let w = copy_value(f, g, v, ty, MH_DEEP(), reg, n)
        if take { res_all(f, g, w, ty, RD_HAND(), reg) }
        place_put(g, q, w)
    }
    if take { src_clear(f, g, src_of(g, v)) }
}

// Does region `to` live longer than region `from`? Numbers of scopes, or one of the regions that belong to somebody else (MR_*)
fn goes_out(g: Low, from: int, to: int) -> bool {
    if from == to { return false }
    if to < 0 { return true }
    if from < 0 { return false }
    let base = g.t.iv.sfirst.d[g.t.inst]
    mut s = from
    while s > to { s = g.t.sc.up.d[base + s] }
    return s == to
}

// ---- what happens to resources inside of a value -----------------------------------------------------------------------------------------
fn RD_MOVE() -> int { return 0 }        // to another region
fn RD_HAND() -> int { return 2 }        // to another region, and code of another task goes on with it
fn RD_END() -> int { return 1 }         // their variable ends: closed if still open

// Every resource inside of value v of type ty
fn res_all(mut f: Front, mut g: Low, v: int, ty: int, how: int, reg: int) {
    if g.dead == 1 || v == no_val() || (mem_bits(f, g, ty) & MV_RES()) == 0 { return }
    let seal = lay_seal(f, ty)
    if seal == SB_ENTRY() { res_one(g, part(g, v, 0), how, reg) ; return }
    // Cells stay where they are
    if seal != 0 { return }
    let r = row(f, g, ty)
    mut at = 0
    if g.l.r.mem.d[r] == 1 { at = part(g, v, 0) } else {
        at = slot_new(g, max2(g.l.r.size.d[r], 8), 8)
        place_put(g, place_at(g, at, 0 - 1, 0, 0, r, ty), v)
    }
    res_call(f, g, at, ty, how, reg)
}
// Entry 0: the resource went to another owner before
fn res_one(mut g: Low, entry: int, how: int, reg: int) {
    if g.dead == 1 { return }
    let there = join_open(g, 0)
    let done = join_open(g, 0)
    edge_pair(g, icmp(g, C_NE(), T_I64(), real(g, entry), num(g, 0)), there, done)
    join_close(g, there)
    if how == RD_END() { rt_call1(g, "rt_entry_end", entry) } else { rt_call2(g, if how == RD_HAND() { "rt_entry_hand" } else { "rt_entry_move" }, entry, reg) }
    edge_to(g, done, no_val())
    join_close(g, done)
}
fn res_call(mut f: Front, mut g: Low, at: int, ty: int, how: int, reg: int) {
    if g.dead == 1 { return }
    let x = real(g, at)
    let y = real(g, reg)
    let q = ints_push(g.m.pool, x)
    ints_push(g.m.pool, y)
    let name = inst_named(f, g, 0, ty * 4 + how, IK_RES())
    emit(g.m, O_CALL(), T_NONE(), q, 2, 0 - 1, name, 0)
}
// res$(address, region): the routine of a type
fn res_body(mut f: Front, mut g: Low, args: int, n: int) {
    let at = fn_param(g, T_I64())
    let reg = fn_param(g, T_I64())
    let ty = args >> 2
    res_place(f, g, place_at(g, at, 0 - 1, 0, 0, row(f, g, ty), ty), args & 3, reg, n)
    ret0(g)
}
fn res_place(mut f: Front, mut g: Low, p: int, how: int, reg: int, n: int) {
    let ty = g.s.pl.ty.d[p]
    let r = g.s.pl.row.d[p]
    if g.dead == 1 { return }
    if of_lang(f, ty, LANG_LIST()) || f.ty.kind.d[ty] == K_ARR() {
        let e = run_elem(f, ty)
        let v = run_seen(f, g, p)
        let c = count_open(g, num(g, 0), part(g, v, 1), g.w.n)
        // What ends, ends with the last one first (spec 3.3)
        let i = count_at(g, c)
        let j = if how == RD_END() { iop(g, O_SUB(), T_I64(), iop(g, O_SUB(), T_I64(), part(g, v, 1), num(g, 1)), i) } else { i }
        res_inner(f, g, place_elem(g, part(g, v, 0), j, row(f, g, e), e, 0), how, reg)
        count_close(g, c)
        return
    }
    let kind = g.l.r.kind.d[r]
    if kind == LK_STRUCT() { for i in irange(0, g.l.r.nf.d[r]) { res_inner(f, g, part_place(f, g, p, if how == RD_END() { g.l.r.nf.d[r] - 1 - i } else { i }), how, reg) } ; return }
    if kind != LK_ENUM() && kind != LK_NICHE() && kind != LK_SHARED() && kind != LK_MENUM() { return }
    let done = join_open(g, 0)
    for i in irange(0, g.l.r.nf.d[r]) {
        let vr = g.l.r.fs.d[r] + i
        if g.l.v.nf.d[vr] > 0 && g.dead == 0 {
            let yes = join_open(g, 0)
            let next = join_open(g, 0)
            edge_pair(g, is_variant(g, p, i), yes, next)
            join_close(g, yes)
            let q = place_variant(g, p, i)
            for k in irange(0, g.l.v.nf.d[vr]) { res_inner(f, g, part_place(f, g, q, if how == RD_END() { g.l.v.nf.d[vr] - 1 - k } else { k }), how, reg) }
            edge_to(g, done, no_val())
            join_close(g, next)
        }
    }
    edge_to(g, done, no_val())
    join_close(g, done)
}
fn res_inner(mut f: Front, mut g: Low, p: int, how: int, reg: int) {
    let ty = g.s.pl.ty.d[p]
    if g.dead == 1 || (mem_bits(f, g, ty) & MV_RES()) == 0 { return }
    let seal = lay_seal(f, ty)
    if seal == SB_ENTRY() { res_one(g, part(g, place_now(g, p), 0), how, reg) } else if seal == 0 { res_call(f, g, place_addr(g, p), ty, how, reg) }
}

// ---- operations of the compiler (std/core/task.rush, mem.rush) ----------------------------------------------------------------------------
fn prim_shared(mut f: Front, mut g: Low, n: int, b: int, c: int, rty: int) -> int {
    let v = cl_get(g, c, 0)
    let ty = cl_ty(g, c, 0)
    let cell = real(g, part(g, v, 0))
    if b == B_CLOSE() {
        if lay_seal(f, ty) != SB_ENTRY() { ice(f, g, "a resource made of several", n) ; return none_of(f, g, rty) }
        let at = ints_push(g.m.pool, cell)
        return val1(g, emit(g.m, O_CALLX(), T_I64(), at, 1, 0 - 1, name_of_str(g.m.names, "rt_entry_close"), 0))
    }
    if b == B_JOIN() {
        // join takes the task (rule M): its value cannot be used again
        let from = cl_get(g, c, 0)
        if g.dead == 0 && holder(g, from) >= 0 {
            mem_at(g)
            let to = mt_temp(g.t, MC_RESOURCE(), n)
            mt_get(g.t, to, 0, holder(g, from), hold_path(g, from), way_mt(hold_way(g, from)) + MV_RES() + MF_KEEP(), n)
        }
    }
    if b == B_JOIN() { return task_join(f, g, n, cell, rty) }
    if b == B_LOCK_BOTH() { return lock_both(f, g, n, c, rty) }
    let ct = ty_arg(f, ty, 0)
    if b == B_LOCK() { return lock_one(f, g, n, c, rty) }
    if b == B_LOCK_PEEK() {
        let r = place_read(g, content_at(f, g, cell, ct, 0 - 1))
        hold_set(g, r, if traced(f, g, ct) { mem_static(g, n) } else { 0 - 1 }, 0, WAY_RO())
        return r
    }
    if b == B_LOCK_RESET() {
        // The new value first: it may be made of the old one
        let value = cl_get(g, c, 1)
        let w = if place_mem(g, content_at(f, g, cell, ct, 0 - 1)) { value } else { place_fast(g, value, lay_parts(g, row(f, g, ct))) }
        if w != value { src_set(g, w, src_of(g, value)) }
        rt_call1(g, "rt_lock_reset", cell)
        content_put(f, g, cell, w, ct, n)
        rt_call1(g, "rt_unlock", cell)
        return no_val()
    }
    if b == B_A_PTR() { return val1(g, cell) }
    return prim_atomic(f, g, b, cell, ct, c, rty)
}
// The parts of v read now
fn place_fast(mut g: Low, v: int, np: int) -> int {
    if v == no_val() { return v }
    let r = val_part(g, v, 0, np)
    hold_as(g, r, v)
    for i in irange(0, np) { part_set(g, r, i, real(g, part(g, r, i))) }
    return r
}

// ---- locks -------------------------------------------------------------------------------------------------------------------------------------
// m.lock(f): the closure stands here, with the content as its parameter
fn lock_one(mut f: Front, mut g: Low, n: int, c: int, rty: int) -> int {
    let cell = real(g, part(g, cl_get(g, c, 0), 0))
    rt_call1(g, "rt_lock", cell)
    let r = lock_body(f, g, n, c, 1, rty)
    rt_call1(g, "rt_unlock", cell)
    return r
}
// Two of them: the one with the lower address first, so that everybody takes them in the same order
fn lock_both(mut f: Front, mut g: Low, n: int, c: int, rty: int) -> int {
    let a = real(g, part(g, cl_get(g, c, 0), 0))
    let b = real(g, part(g, cl_get(g, c, 1), 0))
    rt_call1(g, "rt_lock", iop(g, O_UMIN(), T_I64(), a, b))
    rt_call1(g, "rt_lock", iop(g, O_UMAX(), T_I64(), a, b))
    let r = lock_body(f, g, n, c, 2, rty)
    // The list of what a task holds: the last one goes first
    rt_call1(g, "rt_unlock", iop(g, O_UMAX(), T_I64(), a, b))
    rt_call1(g, "rt_unlock", iop(g, O_UMIN(), T_I64(), a, b))
    return r
}
// The function behind the first `many` arguments of record c, which are cells, with their contents. Its result has left the regions of the cells
fn lock_body(mut f: Front, mut g: Low, n: int, c: int, many: int, rty: int) -> int {
    let fun = cl_get(g, c, many)
    let out = if traced(f, g, rty) { mem_temp(f, g, rty, n) } else { 0 - 1 }
    let level = scope_level(g)
    let count = g.s.ext.shares.v.n
    let s = scope_open(g, MS_LOCK(), n)
    let b = ints_push(g.s.ar, 0)
    ints_push(g.s.ar, 0)
    ints_push(g.s.ar, many)
    ints_push(g.s.ar, n)
    for i in irange(0, 4 * many) { ints_push(g.s.ar, 0) }
    for i in irange(0, many) { cl_place(g, b, i, content_seen(f, g, real(g, part(g, cl_get(g, c, i), 0)), ty_arg(f, cl_ty(g, c, i), 0), n), n) }
    mut r = no_val()
    if g.dead == 0 && is_thing(part(g, fun, 0)) { let t = thing_row(part(g, fun, 0)) ; r = thing_call(f, g, n, t, g.th.k.d[t], b, 0 - 1) }
    else if g.dead == 0 { ice(f, g, "a lock without its function", n) }
    g.s.ar.n = b
    if g.dead == 0 {
        if out >= 0 { r = mem_own(f, g, out, 0, r, rty, n) }
        r = place_fast(g, r, lay_parts(g, row(f, g, rty)))
        // From now on others may change it
        for i in irange(count, count + many) { if g.s.ext.shares.v.d[i] >= 0 { mem_at(g) ; mt_write(g.t, g.s.ext.shares.v.d[i], 0, MF_BELOW(), n) } }
        scopes_free(g, level)
    }
    scope_close(g, s)
    g.s.ext.shares.v.n = count
    g.s.ext.shares.reg.n = count
    return if g.dead == 1 { none_of(f, g, rty) } else { r }
}
fn content_seen(mut f: Front, mut g: Low, cell: int, ty: int, n: int) -> int {
    mut x = 0 - 1
    if g.dead == 0 && traced(f, g, ty) { mem_at(g) ; x = mt_var(g.t, MK_SHARED(), mem_class(f, g, ty), n, 0) }
    ints_push(g.s.ext.shares.v, x)
    ints_push(g.s.ext.shares.reg, if g.dead == 1 { 0 - 1 } else { iop(g, O_ADD(), T_I64(), cell, num(g, SHARED_REGION())) })
    return content_at(f, g, cell, ty, x)
}

// ---- atomics --------------------------------------------------------------------------------------------------------------------------------------
// Numbers of 32 bits in the lower half of the cell, everything else in all of it; floats as their bits
fn res_cell(rty: int) -> int { return if rty == T_I32() || rty == T_F32() { T_I32() } else { T_I64() } }
fn cell_bits(mut g: Low, rty: int, x: int) -> int { return if rty == T_F32() || rty == T_F64() { put_conv(g, O_BITS(), res_cell(rty), x, rty) } else { real(g, x) } }
fn cell_value(mut g: Low, rty: int, x: int) -> int { return if rty == T_F32() || rty == T_F64() { put_conv(g, O_BITS(), rty, x, res_cell(rty)) } else { x } }
fn cell_op(mut g: Low, op: int, ty: int, a: int, b: int, c: int) -> int { return emit(g.m, op, ty, a, b, c, 0, 0) }
fn number_rty(mut f: Front, mut g: Low, ty: int) -> int { let s = row_of_at(f, g, ty) ; return g.l.st.d[s] }

fn atomic_new(mut f: Front, mut g: Low, v: int, ty: int) -> int {
    let b = mem_alloc(f, g, region_task(g), num(g, 16))
    if g.dead == 1 { return b }
    put_store(g, b, 0 - 1, 0, M_I64(), num(g, 0))
    if lay_parts(g, row(f, g, ty)) == 0 { return b }
    let rt = number_rty(f, g, ty)
    put_store(g, b, 0 - 1, 0, if res_cell(rt) == T_I32() { M_I32() } else { M_I64() }, cell_bits(g, rt, part(g, v, 0)))
    return b
}

// n values of type ty are made one after the other. When they are atomic numbers their cells lie side by side: tasks that go through them
// again and again (a ring) pay for each gap between two chunks. The room is taken as one piece and given back at once, so the region goes
// on there. A row with more than CELLS_MOST bytes takes the chunks as they come: nobody goes round in it from the inner caches
fn CELLS_MOST() -> int { return 1 << 18 }
fn cells_room(mut f: Front, mut g: Low, ty: int, n: int) {
    if g.dead == 1 || lay_seal(f, ty) != SB_NUMBER() || g.s.ext.consts.run == 1 { return }
    let r = region_task(g)
    let bytes = iop(g, O_MUL(), T_I64(), real(g, n), num(g, 16))
    let to = iop(g, O_ADD(), T_I64(), put_load(g, T_I64(), r, 0 - 1, 0, M_I64()), bytes)
    let done = join_open(g, 0)
    let full = join_open(g, 0)
    let some = join_open(g, 0)
    edge_pair(g, icmp(g, C_ULT(), T_I64(), to, put_load(g, T_I64(), r, 0 - 1, 8, M_I64())), done, full)
    join_close(g, full)
    edge_pair(g, icmp(g, C_ULT(), T_I64(), iop(g, O_SUB(), T_I64(), bytes, num(g, 1)), num(g, CELLS_MOST())), some, done)
    join_close(g, some)
    let p = rt_call3(g, "rt_region_more", T_I64(), r, bytes, num(g, 16))
    rt_call3(g, "rt_region_give", T_NONE(), r, p, bytes)
    edge_to(g, done, no_val())
    join_close(g, done)
}

fn prim_atomic(mut f: Front, mut g: Low, b: int, cell: int, ty: int, c: int, rty: int) -> int {
    if lay_parts(g, row(f, g, ty)) == 0 { return if b == B_A_CAS() { val1(g, truth(g, true)) } else { no_val() } }
    let rt = number_rty(f, g, ty)
    let it = res_cell(rt)
    if b == B_A_LOAD() { return val1(g, cell_value(g, rt, cell_op(g, O_ALOAD(), it, cell, 0 - 1, 0 - 1))) }
    let x = real(g, cl_num(g, c, 1))
    if b == B_A_STORE() { cell_op(g, O_ASTORE(), T_NONE(), cell, cell_bits(g, rt, x), 0 - 1) ; return no_val() }
    if b == B_A_SWAP() { return val1(g, cell_value(g, rt, cell_op(g, O_ASWAP(), it, cell, cell_bits(g, rt, x), 0 - 1))) }
    if b == B_A_CAS() {
        let old = cell_bits(g, rt, x)
        let new = cell_bits(g, rt, cl_num(g, c, 2))
        return val1(g, icmp(g, C_EQ(), it, cell_op(g, O_ACAS(), it, cell, old, new), old))
    }
    if (b == B_A_ADD() || b == B_A_SUB()) && (ty == TY_INT() || ty == TY_U64() || ty == TY_I32() || ty == TY_U32()) {
        let by = if b == B_A_ADD() { x } else { iop(g, O_SUB(), it, kst(g, it, 0), x) }
        return val1(g, cell_op(g, O_AADD(), it, cell, real(g, by), 0 - 1))
    }
    // Everything else: again until nobody was faster
    let cur = cur_new(g, 1)
    cur_set(g, cur, cell_op(g, O_ALOAD(), it, cell, 0 - 1, 0 - 1))
    let w = g.w.n
    ints_push(g.w, cur)
    let out = join_open(g, 0)
    let head = head_open(g, w)
    let old = g.cur.d[cur]
    let seen = cell_value(g, rt, old)
    mut new = 0
    if b == B_A_ADD() || b == B_A_SUB() {
        if is_float_ty(ty) { new = put2(g, if b == B_A_ADD() { O_FADD() } else { O_FSUB() }, rt, seen, x) }
        else { new = wrap_to(g, ty, iop(g, if b == B_A_ADD() { O_ADD() } else { O_SUB() }, T_I64(), seen, x)) }
    } else { new = choose(g, ar_cmp(g, if b == B_A_MAX() { OP_GT() } else { OP_LT() }, ty, x, seen), x, seen) }
    let got = cell_op(g, O_ACAS(), it, cell, old, cell_bits(g, rt, new))
    let back = join_open(g, 0)
    edge_pair(g, icmp(g, C_EQ(), it, got, old), out, back)
    join_close(g, back)
    cur_set(g, cur, got)
    head_close(g, head)
    join_close(g, out)
    return val1(g, seen)
}

// A field that only the operations of the library may touch
fn seal_error(mut f: Front, mut g: Low, ty: int, n: int) {
    let kind = if of_lang(f, ty, LANG_MUTEX()) { 1 } else if of_lang(f, ty, LANG_ATOMIC()) { 2 } else if of_lang(f, ty, LANG_ONCE()) { 3 } else { 0 }
    if kind == 0 || g.dead == 1 { return }
    if pkg_of(f, g.s.ac.d.d[g.s.act]) == 1 { return }
    let m = low_err(f, g, 516, n)
    say(f, "other tasks may change what a `")
    say_ty(f, ty)
    say(f, "` holds at any time, so its field cannot be used directly")
    why(f, m, f.ast.at.d[n])
    say(f, if kind == 1 { "call `.lock(|v| v)` to read it, `.lock(|mut v| v = x)` to change it" } else if kind == 2 { "call `.load()` to read it, `.store(x)` to change it" } else { "call `.get()`" })
    g.dead = 1
}
