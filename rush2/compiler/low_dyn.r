// Values whose code is chosen while the program runs: `dyn fn` and `dyn Trait`. Language: spec 2.4, memory: docs/flow.md
//
// Such a value has two parts: the address of a table, never 0, and the address of its data, 0 = there is none. The data are the variables a
// closure has kept, or the value whose type has the trait, in memory of its own. Equal code and equal types share one table:
//
//   0   bytes of the data
//   8   copies the data: copy$(to, from, region), 0 = the bytes suffice; once for what the data own, once for all they refer to
//   24  gives back what the data hold open, 0 = nothing
//   32  the function; of a trait: the functions a dyn value calls through its table (`by_table`) in the order of their declaration, then those
//       of its parents. 0 = no dyn value calls it anywhere in a closed program.
//       A table saved by a cell must also answer calls from future cells.
//
// The functions in it get the address of the data first and have a signature that follows from the type alone (low_env.r).

struct DynTabs {
    name: Ints, ty: Ints, to: Ints,     // name of the data of the program; type of what the table describes, unit = nothing; the dyn type, 0 = a `dyn fn`
    from: Ints, count: Ints, code: Ints,        // the functions: names, -1 = never called
    near: Ints, deep: Ints,             // names of the routines that copy, -1 = none
    map: Imap,                          // by function, or by type and trait
    cto: Ints, cm: Ints, cxt: Ints, cslot: Ints,        // what is called through tables: dyn type, function of the trait, types of the call, place
    copied: int,                        // 1 = the program copies such values
    persist: bool,                      // a later cell can call methods not reached in this one
    routines: int, done: int, seen: int         // tables whose routines are asked for; tables and calls that were brought together
}
fn dtabs_new() -> DynTabs {
    return DynTabs { name: ints_new(16), ty: ints_new(16), to: ints_new(16), from: ints_new(16), count: ints_new(16), code: ints_new(64), near: ints_new(16),
                     deep: ints_new(16), map: imap_new(64), cto: ints_new(16), cm: ints_new(16), cxt: ints_new(16), cslot: ints_new(16),
                     copied: 0, persist: false, routines: 0, done: 0, seen: 0 }
}
fn DT_COPY() -> int { return 8 }
fn DT_DEEP() -> int { return 16 }
fn DT_CODE() -> int { return 32 }
fn IK_DYNCOPY() -> int { return 5 }     // args: 1 = everything the data refer to

// ---- tables --------------------------------------------------------------------------------------------------------------------------
// A new table with n functions for data of type ty
fn dtab_new(mut g: Low, key: int, ty: int, to: int, n: int, name: int) -> int {
    ints_push(g.s.ext.tabs.ty, ty)
    ints_push(g.s.ext.tabs.to, to)
    ints_push(g.s.ext.tabs.from, g.s.ext.tabs.code.n)
    ints_push(g.s.ext.tabs.count, n)
    for i in irange(0, n) { ints_push(g.s.ext.tabs.code, 0 - 1) }
    ints_push(g.s.ext.tabs.near, 0 - 1)
    ints_push(g.s.ext.tabs.deep, 0 - 1)
    let t = ints_push(g.s.ext.tabs.name, name)
    imap_put(g.s.ext.tabs.map, key, t + 1)
    return t
}

// The table of function x with data of type ty: its name. The second walk keeps other variables than the first one, which has copied nothing
fn dtab_fn(mut g: Low, x: int, ty: int) -> int {
    let old = imap_get(g.s.ext.tabs.map, x + 1) - 1
    if old >= 0 { g.s.ext.tabs.ty.d[old] = ty ; return g.s.ext.tabs.name.d[old] }
    mut b = bytes_new(64)
    put_name(b, g.m.names, g.s.ist.name.d[x])
    put_str(b, "$table")
    let t = dtab_new(g, x + 1, ty, 0, 1, name_of(g.m.names, b.d, 0, b.n))
    g.s.ext.tabs.code.d[g.s.ext.tabs.from.d[t]] = g.s.ist.name.d[x]
    return g.s.ext.tabs.name.d[t]
}

// The table of values of type ty as the dyn type `to`
fn dtab_trait(mut f: Front, mut g: Low, ty: int, to: int) -> int {
    let key = (1 << 60) + (ty << 30) + to
    let old = imap_get(g.s.ext.tabs.map, key) - 1
    if old >= 0 { return g.s.ext.tabs.name.d[old] }
    mut b = bytes_new(64)
    put_str(b, "dyn$")
    put_int(b, ty)
    put(b, 46)
    put_int(b, to)
    let count = dtab_slot(f, g, to, 0, 0)
    let t = dtab_new(g, key, ty, to, count, name_of(g.m.names, b.d, 0, b.n))
    return g.s.ext.tabs.name.d[t]
}

fn trait_types(mut f: Front, me: int, t: int) -> int {
    let base = f.ix.stk.n
    ints_push(f.ix.stk, me)
    let args = f.ty.b.d[t]
    for i in irange(0, tl_len(f.ty, args)) { ints_push(f.ix.stk, tl_at(f.ty, args, i)) }
    return stk_list(f, base)
}

// The place of trait function m with the types xt in the tables of a dyn type, -1 = none. m = 0: how many there are
fn dtab_slot(mut f: Front, mut g: Low, to: int, m: int, xt: int) -> int {
    let base = f.ix.stk.n
    ints_push(f.ix.stk, f.ty.a.d[to])
    parents_all(f, base, to)
    let last = f.ix.stk.n
    mut slot = 0
    mut hit = 0 - 1
    for i in irange(base, last) {
        let t = f.ix.stk.d[i]
        let list = info(f, f.ty.a.d[t], I_MEMBERS())
        for j in irange(0, pool_len(f, list)) {
            let x = pool_at(f, list, j)
            if by_table(f, x) {
                if m == 0 && g.s.ext.tabs.persist { dtab_called(g, to, x, trait_types(f, to, t), slot) }
                if hit < 0 && x == m { if trait_types(f, to, t) == xt { hit = slot } }
                slot += 1
            }
        }
    }
    f.ix.stk.n = base
    return if m == 0 { slot } else { hit }
}

// The type of trait function m for the types xt, without its receiver
// A fn parameter is normally a compile-time value. Across a trait table
// the caller supplies (entry point, borrowed environment) for this call
// only. Keep the ordinary signature in the checker and on both sides of
// the thunk. Neither pointer is a storable dyn fn.
fn CT_BORROWED() -> int { return 9 }
fn callback_pair(mut f: Front) -> int { return ty_make(f.ty, K_TUPLE(), tl_two(f.ty, TY_INT(), TY_INT()), 0) }

fn member_type(mut f: Front, m: int, xt: int) -> int {
    let t = ty_head(f.ty, ty_subst(f.ty, fn_type(f, m), fn_pars(f, m), xt))
    let base = f.ix.stk.n
    for i in irange(1, tl_len(f.ty, f.ty.a.d[t])) {
        let p = tl_at(f.ty, f.ty.a.d[t], i)
        ints_push(f.ix.stk, if ty_kind(f, p) == K_FN() { callback_pair(f) } else { p })
    }
    return ty_make(f.ty, K_FN(), stk_list(f, base), f.ty.b.d[t])
}

// A dyn value calls trait function m with the types xt, number `slot` of its table: every table of this dyn type needs its function
fn dtab_called(mut g: Low, to: int, m: int, xt: int, slot: int) {
    let key = (3 << 60) + (to << 28) + slot
    if imap_get(g.s.ext.tabs.map, key) != 0 { return }
    imap_put(g.s.ext.tabs.map, key, 1)
    ints_push(g.s.ext.tabs.cto, to)
    ints_push(g.s.ext.tabs.cm, m)
    ints_push(g.s.ext.tabs.cxt, xt)
    ints_push(g.s.ext.tabs.cslot, slot)
}

// Asks for what the tables need. Called when no function waits any more, and again when these are made
fn dtabs_more(mut f: Front, mut g: Low) {
    let nt = g.s.ext.tabs.name.n
    let nc = g.s.ext.tabs.cto.n
    for t in irange(0, nt) {
        let to = g.s.ext.tabs.to.d[t]
        if to != 0 {
            for c in irange(if t < g.s.ext.tabs.done { g.s.ext.tabs.seen } else { 0 }, nc) { if g.s.ext.tabs.cto.d[c] == to { dtab_fill(f, g, t, c) } }
        }
    }
    g.s.ext.tabs.done = nt
    g.s.ext.tabs.seen = nc
    if g.s.ext.tabs.copied == 0 || g.s.me.phase == 1 { return }
    while g.s.ext.tabs.routines < nt {
        let r = g.s.ext.tabs.routines
        let ty = g.s.ext.tabs.ty.d[r]
        g.s.ext.tabs.routines += 1
        let bits = mem_bits(f, g, ty)
        if (bits & MV_OWN()) != 0 { g.s.ext.tabs.near.d[r] = copy_name(f, g, ty, MH_COPY(), 0) }
        if bits != 0 { g.s.ext.tabs.deep.d[r] = copy_name(f, g, ty, MH_DEEP(), 0) }
    }
}

// The function of table t for call c: the one of its type, entered with the address of the data
fn dtab_fill(mut f: Front, mut g: Low, t: int, c: int) {
    let m = g.s.ext.tabs.cm.d[c]
    let xt = g.s.ext.tabs.cxt.d[c]
    let base = f.ix.stk.n
    ints_push(f.ix.stk, g.s.ext.tabs.ty.d[t])
    for i in irange(1, tl_len(f.ty, xt)) { ints_push(f.ix.stk, tl_at(f.ty, xt, i)) }
    let x = address_inst(f, g, m, stk_list(f, base), member_type(f, m, xt), 1)
    g.s.ext.tabs.code.d[g.s.ext.tabs.from.d[t] + g.s.ext.tabs.cslot.d[c]] = g.s.ist.name.d[x]
}

// Writes the tables when every function has its name
fn dtabs_write(mut f: Front, mut g: Low) {
    for t in irange(0, g.s.ext.tabs.name.n) {
        let ty = g.s.ext.tabs.ty.d[t]
        let n = g.s.ext.tabs.count.d[t]
        let start = g.m.bytes.n
        put_u64(g.m.bytes, row_of_size(f, g, ty))
        for i in irange(1, DT_CODE() / 8 + n) { put_u64(g.m.bytes, 0) }
        dat_add(g.m, g.s.ext.tabs.name.d[t], 8, start, DT_CODE() + 8 * n, 0)
        if g.s.ext.tabs.near.d[t] >= 0 { dat_ptr(g.m, DT_COPY(), g.s.ext.tabs.near.d[t]) }
        if g.s.ext.tabs.deep.d[t] >= 0 { dat_ptr(g.m, DT_DEEP(), g.s.ext.tabs.deep.d[t]) }
        for i in irange(0, n) {
            let x = g.s.ext.tabs.code.d[g.s.ext.tabs.from.d[t] + i]
            if x >= 0 { dat_ptr(g.m, DT_CODE() + 8 * i, x) }
        }
    }
}

// ---- making such a value ---------------------------------------------------------------------------------------------------------------
fn conv_dyn(mut f: Front, mut g: Low, v0: int, ty0: int, to: int, n: int) -> int {
    mut v = v0
    mut ty = ty0
    if g.dead == 1 { return none_of(f, g, to) }
    if ty_kind(f, ty) == K_MUT() {
        let q = place_given(f, g, v, ty)
        ty = g.s.pl.ty.d[q]
        v = place_get(f, g, q, n)
    }
    if ty == to { return v }
    if ty_kind(f, to) == K_FN() { return conv_caller(f, g, v, ty, to) }
    let r = if ty_kind(f, to) == K_DFN() { fn_kept(f, g, part(g, v, 0), to, n) } else { boxed(f, g, v, ty, to, n) }
    return if g.dead == 1 { none_of(f, g, to) } else { r }
}

// The value in the table t with its data at `data`, which variable x of the trace owns
fn dyn_value(mut g: Low, t: int, data: int, x: int) -> int {
    let r = val2(g, addr_of(g, t), data)
    hold_set(g, r, x, 0, 0)
    return r
}

// The function p, known while compiling, as a value of type `to`
fn fn_kept(mut f: Front, mut g: Low, p: int, to: int, n: int) -> int {
    let fty = ty_make(f.ty, K_FN(), f.ty.a.d[to], f.ty.b.d[to])
    if !is_thing(p) { ice(f, g, "a function that is not known", n) ; g.dead = 1 ; return 0 }
    let t = thing_row(p)
    let k = g.th.k.d[t]
    if k == CT_BORROWED() { return callback_kept(f, g, n) }
    if k == CT_DYN() { if g.th.b.d[t] == to { return g.th.a.d[t] } }
    let x = mem_temp(f, g, to, n)
    if k == CT_FN() { return dyn_value(g, dtab_fn(g, address_inst(f, g, g.th.a.d[t], g.th.b.d[t], fty, 0), TY_UNIT()), num(g, 0), x) }
    if k == CT_VARIANT() { return dyn_value(g, dtab_fn(g, variant_inst(f, g, g.th.a.d[t], g.th.b.d[t], fty), TY_UNIT()), num(g, 0), x) }
    if k != CT_CLOSURE() {
        let m = low_err(f, g, 512, n)
        say(f, "which function is meant here is decided while the program runs")
        why(f, m, f.ast.at.d[n])
        say(f, "write the wanted type at each of its choices: `let f: dyn fn(..) = if a { x } else { y }`")
        g.dead = 1
        return 0
    }
    let e = env_value(f, g, t, ENV_COPY())
    let made = body_inst(f, g, g.th.a.d[t], e, fty)
    let size = env_size(f, g, e)
    if size == 0 || g.dead == 1 { return dyn_value(g, dtab_fn(g, made, TY_UNIT()), num(g, 0), x) }
    let data = mem_block(f, g, x, mt_elem(g.t, 0), size, 16, n)
    env_fill(f, g, e, data, x, n)
    return dyn_value(g, dtab_fn(g, made, env_type(g, e)), data, x)
}

// The function that makes variant i (-1 = a structure) of type ty, called by address
fn variant_inst(mut f: Front, mut g: Low, ty: int, i: int, fty: int) -> int {
    let key = (1 << 61) + (ty << 30) + i + 1
    mut e = imap_get(g.s.ext.tabs.map, key) - 1
    if e < 0 {
        e = env_row(g, f.ty.a.d[ty], ty, i + 2, 0)
        g.s.ext.env.fty.d[e] = fty
        imap_put(g.s.ext.tabs.map, key, e + 1)
    }
    return inst_of(f, g, f.ty.a.d[ty], e, IK_CALL())
}

// Value v of type ty behind an address of its own, with the table of its type
fn boxed(mut f: Front, mut g: Low, v: int, ty: int, to: int, n: int) -> int {
    let r = row(f, g, ty)
    if (g.l.r.bits.d[r] & LB_CT()) != 0 {
        let m = low_err(f, g, 515, n)
        say(f, "this value contains a function that is known only while compiling, so it cannot become `")
        say_ty(f, to)
        say(f, "`")
        why(f, m, f.ast.at.d[n])
        say(f, "a chain gives its elements to a list with `.collect()`; a structure keeps a function in a field of type `dyn fn(..)`")
        g.dead = 1
        return 0
    }
    let x = mem_temp(f, g, to, n)
    let size = g.l.r.size.d[r]
    mut data = num(g, 0)
    if size > 0 {
        let path = mt_elem(g.t, 0)
        data = mem_block(f, g, x, path, size, max2(g.l.r.align.d[r], 8), n)
        let q = place_at(g, data, 0 - 1, 0, 0, r, ty)
        place_hold(g, q, x, path, 0)
        place_set(f, g, q, v, ty, n)
    }
    return dyn_value(g, dtab_trait(f, g, ty, to), data, x)
}

// A stored closure where a function is wanted that is compiled into its place
fn conv_caller(mut f: Front, mut g: Low, v: int, ty: int, to: int) -> int {
    if g.dead == 1 { return none_of(f, g, to) }
    return val1(g, thing_new(g, CT_DYN(), mem_snap(f, g, v, ty, g.m.pos), ty, 0))
}

// ---- calls -----------------------------------------------------------------------------------------------------------------------------------
// Calls the function number `slot` in the table of value v, whose type is fty, with the arguments of record c
// how: CM_*; at: the place of the value when the function changes it, otherwise the value
fn dtab_call(mut f: Front, mut g: Low, v: int, slot: int, fty: int, c: int, how: int, at: int) -> int {
    let code = put_load(g, T_I64(), real(g, part(g, v, 0)), 0 - 1, DT_CODE() + 8 * slot, M_I64() + MF_RO())
    return cl_address(f, g, c, fty, code, part(g, v, 1), how, at)
}

// Calls the stored closure v of type fty with the arguments of record c, which is taken off
fn dyn_call(mut f: Front, mut g: Low, n: int, v: int, fty: int, c: int) -> int {
    if g.dead == 1 { g.s.ar.n = c ; return none_of(f, g, ty_made(f, g, n)) }
    return dtab_call(f, g, v, 0, ty_make(f.ty, K_FN(), f.ty.a.d[fty], f.ty.b.d[fty]), c, CM_KEPT(), v)
}

fn callback_kept(mut f: Front, mut g: Low, n: int) -> int {
    low_err(f, g, 413, n)
    say(f, "a borrowed callback cannot outlive a dynamic call; take a `dyn fn` to keep it")
    g.dead = 1
    return 0
}

fn callback_value(mut f: Front, mut g: Low, v: int, ty: int, n: int, saved: int) -> int {
    let p = part(g, v, 0)
    if is_thing(p) {
        let t = thing_row(p)
        let k = g.th.k.d[t]
        let a = g.th.a.d[t]
        let b = g.th.b.d[t]
        if k == CT_BORROWED() { return a }
        if k == CT_DYN() {
            let code = put_load(g, T_I64(), real(g, part(g, a, 0)), 0 - 1, DT_CODE(), M_I64() + MF_RO())
            return val2(g, code, part(g, a, 1))
        }
        if k == CT_FN() { return val2(g, inst_addr(g, address_inst(f, g, a, b, ty, 0)), num(g, 0)) }
        if k == CT_VARIANT() { return val2(g, inst_addr(g, variant_inst(f, g, a, b, ty)), num(g, 0)) }
        if k == CT_CLOSURE() {
            let e = env_value(f, g, t, ENV_CALLBACK())
            let made = body_inst(f, g, a, e, ty)
            let base = slot_new(g, max2(env_size(f, g, e), 8), 16)
            let point = env_trace(f, g, e, made, 0 - 1, 0, n)
            env_fill_at(f, g, e, base, 0 - 1, n, saved, point)
            return val2(g, inst_addr(g, made), base)
        }
    }
    low_err(f, g, 512, n)
    say(f, "this callback needs a known function, a closure or a `dyn fn`")
    g.dead = 1
    return 0
}

// Calls trait function m of a dyn value, the first argument of record c
fn dyn_method(mut f: Front, mut g: Low, n: int, m: int, xt: int, c: int) -> int {
    let to = ty_head(f.ty, tl_at(f.ty, xt, 0))
    let slot = if by_table(f, m) { dtab_slot(f, g, to, m, xt) } else { 0 - 1 }
    if slot < 0 {
        let e = low_err(f, g, 514, n)
        say(f, "`")
        say_name(f, f.de.name.d[m])
        say(f, "` cannot be called on a value of type `")
        say_ty(f, to)
        say(f, "`")
        why(f, e, f.ast.at.d[f.de.node.d[m]])
        say(f, if info(f, m, I_GENS()) != 0 { "it has types of its own: each of them needs another function, and the value brings none of them along; call it where the type is still known" }
               else { "it uses the type of the value for more than `self`, and this type is known only while the program runs; call it where the type is still known" })
        g.dead = 1
        g.s.ar.n = c
        return 0
    }
    let at = cl_get(g, c, 0)
    let lent = cl_kind(g, c, 0) == 2
    // The parts alone: nothing leaves the place
    let v = if lent { place_read(g, at) } else { at }
    dtab_called(g, to, m, xt, slot)
    // The other arguments in a record of their own
    let np = cl_np(g, c) - 1
    let b = ints_push(g.s.ar, 0)
    ints_push(g.s.ar, 0)
    ints_push(g.s.ar, np)
    ints_push(g.s.ar, n)
    for i in irange(0, 4 * np) { let x = g.s.ar.d[c + CL_HEAD() + 4 + i] ; ints_push(g.s.ar, x) }
    let saved = g.s.w2.n
    for i in irange(0, np) {
        let ty = ty_head(f.ty, cl_ty(g, b, i))
        if cl_kind(g, b, i) != 1 || f.ty.kind.d[ty] != K_FN() { continue }
        let y = cl_at(g, b, i)
        let fun = callback_value(f, g, cl_get(g, b, i), ty, y, saved)
        if g.dead == 1 { g.s.ar.n = c ; g.s.w2.n = saved ; return no_val() }
        cl_val(f, g, b, i, fun, callback_pair(f), y)
    }
    let r = dtab_call(f, g, v, slot, member_type(f, m, xt), b, if lent { CM_MUT() } else { CM_READ() }, at)
    cl_back(f, g, saved)
    g.s.ar.n = c
    return r
}

// ---- copies ------------------------------------------------------------------------------------------------------------------------------------
fn dyn_copied(mut f: Front, mut g: Low, v: int, how: int, reg: int) -> int {
    let table = real(g, part(g, v, 0))
    let data = real(g, part(g, v, 1))
    let to = real(g, reg)
    let at = ints_push(g.m.pool, table)
    ints_push(g.m.pool, data)
    ints_push(g.m.pool, to)
    g.s.ext.tabs.copied = 1
    let name = inst_named(f, g, 0, b2i(how == MH_DEEP()), IK_DYNCOPY())
    return val2(g, table, emit(g.m, O_CALL(), T_I64(), at, 3, 0 - 1, name, 0))
}

// dyn_copy$(table, data, region) -> address of the new data
fn dyn_copy_body(mut f: Front, mut g: Low, deep: int) {
    let table = fn_param(g, T_I64())
    let data = fn_param(g, T_I64())
    let reg = fn_param(g, T_I64())
    let some = join_open(g, 0)
    let none = join_open(g, 0)
    edge_pair(g, icmp(g, C_NE(), T_I64(), data, num(g, 0)), some, none)
    join_close(g, none)
    ret1(g, num(g, 0))
    join_close(g, some)
    let size = put_load(g, T_I64(), table, 0 - 1, 0, M_I64() + MF_RO())
    let to = mem_alloc(f, g, reg, size)
    let routine = put_load(g, T_I64(), table, 0 - 1, if deep == 1 { DT_DEEP() } else { DT_COPY() }, M_I64() + MF_RO())
    let own = join_open(g, 0)
    let plain = join_open(g, 0)
    edge_pair(g, icmp(g, C_NE(), T_I64(), routine, num(g, 0)), own, plain)
    join_close(g, plain)
    emit(g.m, O_MCOPY(), T_NONE(), to, data, size, 0, 0)
    ret1(g, to)
    join_close(g, own)
    let at = ints_push(g.m.pool, routine)
    ints_push(g.m.pool, to)
    ints_push(g.m.pool, data)
    ints_push(g.m.pool, reg)
    emit(g.m, O_CALLP(), T_NONE(), at, 4, 0 - 1, 0, 0)
    ret1(g, to)
}

// The data go back to their region
fn dyn_give(mut f: Front, mut g: Low, v: int, reg: int) {
    let data = real(g, part(g, v, 1))
    let some = join_open(g, 0)
    let done = join_open(g, 0)
    edge_pair(g, icmp(g, C_NE(), T_I64(), data, num(g, 0)), some, done)
    join_close(g, some)
    region_give(g, reg, data, put_load(g, T_I64(), real(g, part(g, v, 0)), 0 - 1, 0, M_I64() + MF_RO()))
    edge_to(g, done, no_val())
    join_close(g, done)
}

// ---- functions called by address that nobody wrote ------------------------------------------------------------------------------------------------
// The body of variant_inst: the arguments of record c become the fields of a value, which goes to ret
fn variant_body(mut f: Front, mut g: Low, e: int, c: int, ret: int, n: int) {
    let t = thing_new(g, CT_VARIANT(), g.s.ext.env.args.d[e], g.s.ext.env.clo.d[e] - 2, 0)
    thing_call(f, g, n, thing_row(t), CT_VARIANT(), c, ret)
}
