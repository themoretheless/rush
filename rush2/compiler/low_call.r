// Calls: whose code is meant, arguments, expansion, calls of instances. Design: docs/lower.md section 4
//
// A call that is being prepared is a record in g.s.ar: declaration, list of types, number of parameters, node, then for each parameter
// what it gets: 0 nothing yet, 1 a value, 2 a place that may change; its number; its type; its node.

struct Insts {                          // functions to be made: declaration, list of types, name; state 0 waiting, 1 first walk done, 2 finished
    d: Ints, args: Ints, name: Ints, state: Ints,
    fun: Ints,                          // number in g.m, -1 = none yet
    kind: Ints,                         // IK_*
    map: Imap, names: Imap,             // by kind, declaration and types; names that are taken
    many: Ints,                         // by declaration: how many there are
    way: Ints, ways: Ints,              // how parameters travel (low_inst.r): start of its record
    now: int, npar: int,                // the one that is made: its number, parameters so far
    resv: int, resa: int,               // its result: variable of the trace, address
    spent: int,                         // nodes of the functions that were expanded into it. Not instructions: the second walk writes others
    whole: int                          // 1 = nothing is expanded that can be called
}

fn IK_FN() -> int { return 0 }
fn IK_ENTRY() -> int { return 1 }       // main with its result turned into a status
fn IK_CONST() -> int { return 2 }       // an expression as a function without parameters: d = declaration, args = row of f.va (consts.r)
fn IK_TEST() -> int { return 3 }
fn IK_EQ() -> int { return 4 }          // routines of a type (low_eq.r), args = the type
fn IK_COPY() -> int { return 6 }        // args = type * 2 + 1 for deep copies
fn IK_COPYRUN() -> int { return 7 }
fn IK_BODY() -> int { return 8 }        // a body with variables of the function around it, args = its row in low_env.r
fn IK_CALL() -> int { return 9 }        // a function that is called by address, args = its row in low_env.r
fn IK_RES() -> int { return 12 }        // what happens to the resources of a type, args = type * 4 + RD_*
fn IK_SIGN() -> int { return 10 }       // no function: what the memory analysis knows of a call by address, args = type * 4 + CM_*
fn IK_LANES() -> int { return 11 }      // sums of blocks (low_acc.r), args = type * 2 + 1 for products

fn insts_new() -> Insts {
    return Insts { d: ints_new(256), args: ints_new(256), name: ints_new(256), state: ints_new(256), fun: ints_new(256), kind: ints_new(256),
                   map: imap_new(1024), names: imap_new(1024), many: ints_new(256), way: ints_new(256), ways: ints_new(1024),
                   now: 0, npar: 0, resv: 0 - 1, resa: 0 - 1, spent: 0, whole: 0 }
}

fn inst_of(mut f: Front, mut g: Low, d: int, args: int, kind: int) -> int {
    let key = ((d * 16 + kind + 1) << 32) + args
    let old = imap_get(g.s.ist.map, key)
    if old != 0 {
        if wished(g, old - 1) { g.s.me.wish.d[old - 1] = 0 }
        return old - 1
    }
    upto(g.s.ist.many, f.de.kind.n)
    let k = g.s.ist.many.d[d]
    g.s.ist.many.d[d] = k + 1
    let x = ints_push(g.s.ist.d, d)
    ints_push(g.s.ist.args, args)
    ints_push(g.s.ist.kind, kind)
    ints_push(g.s.ist.state, 0)
    ints_push(g.s.ist.fun, 0 - 1)
    imap_put(g.s.ist.map, key, x + 1)
    ints_push(g.s.ist.name, inst_name(f, g, d, args, kind, k))
    if x == 100000 {
        low_err(f, g, 511, f.de.node.d[d])
        say(f, "more than 100,000 different functions are made of generic ones; this one is made again and again with other types")
    }
    return x
}

// The name of an instance that may be new. Never `name.d[inst_of(…)]`: the table is looked up first there, and inst_of may move it
fn inst_named(mut f: Front, mut g: Low, d: int, args: int, kind: int) -> int {
    let x = inst_of(f, g, d, args, kind)
    return g.s.ist.name.d[x]
}

// module.name, module.Type.name; $N for the forms of a generic function
fn inst_name(mut f: Front, mut g: Low, d: int, args: int, kind: int, k: int) -> int {
    mut b = bytes_new(64)
    if kind == IK_ENTRY() { return name_of_str(g.m.names, "main") }
    if kind == IK_RES() { put_str(b, "res$") ; put_int(b, args) ; return name_of(g.m.names, b.d, 0, b.n) }
    if kind == IK_SIGN() { return name_of_str(g.m.names, "call$") }
    if kind >= IK_EQ() && kind <= IK_COPYRUN() || kind == IK_LANES() {
        put_str(b, if kind == IK_EQ() { "eq$" } else if kind == IK_LANES() { "sum$" } else if kind == IK_COPY() { "copy$" } else if kind == IK_COPYRUN() { "copy_run$" } else { "dyn_copy$" })
        put_int(b, args)
        return name_of(g.m.names, b.d, 0, b.n)
    }
    let m = f.ix.mnode.d[f.de.mod.d[d]]
    if m > 1 { put_module(b, f, m) ; put(b, 46) }
    let own = f.de.own.d[d]
    if own != 0 {
        if f.de.kind.d[own] == D_IMPL() {
            put_type(b, f, ty_plain(f, info(f, own, I_SELF())))
            if info(f, own, I_TRAIT()) != 0 { put(b, 46) ; put_name(b, f.nm, f.de.name.d[f.ty.a.d[info(f, own, I_TRAIT())]]) }
        } else { put_name(b, f.nm, f.de.name.d[own]) }
        put(b, 46)
    }
    if f.de.name.d[d] != 0 { put_name(b, f.nm, f.de.name.d[d]) } else { put_str(b, "fn") }
    if kind == IK_CONST() { put_str(b, "$value") }
    if kind == IK_TEST() { put_str(b, "$test") ; put_int(b, d) }
    if kind == IK_BODY() { put_str(b, "$body") }
    if kind == IK_CALL() { put_str(b, "$call") }
    if args != 0 || k > 0 { put(b, 36) ; put_int(b, k) }
    // Types of an impl have other signs than names may have
    for i in irange(0, b.n) { if !rd_is_word(b.d[i]) && b.d[i] != 46 { b.d[i] = 95 } }
    let name = name_of(g.m.names, b.d, 0, b.n)
    if imap_get(g.s.ist.names, name + 1) == 0 { imap_put(g.s.ist.names, name + 1, 1) ; return name }
    put(b, 36)
    put_int(b, d)
    put(b, 46)
    put_int(b, k)
    return name_of(g.m.names, b.d, 0, b.n)
}
// The type without its arguments, for names
fn ty_plain(mut f: Front, ty: int) -> int {
    if f.ty.kind.d[ty] == K_NOM() && f.ty.b.d[ty] != 0 { return ty_make(f.ty, K_NOM(), f.ty.a.d[ty], 0) }
    return ty
}

// ---- preparing a call ----------------------------------------------------------------------------------------------------------
fn CL_HEAD() -> int { return 4 }
fn cl_open(mut f: Front, mut g: Low, d: int, args: int, n: int) -> int {
    sig(f, d)
    let np = info(f, d, I_NPAR())
    let c = ints_push(g.s.ar, d)
    ints_push(g.s.ar, args)
    ints_push(g.s.ar, np)
    ints_push(g.s.ar, n)
    for i in irange(0, 4 * np) { ints_push(g.s.ar, 0) }
    return c
}
fn cl_d(g: Low, c: int) -> int { return g.s.ar.d[c] }
fn cl_args(g: Low, c: int) -> int { return g.s.ar.d[c + 1] }
fn cl_np(g: Low, c: int) -> int { return g.s.ar.d[c + 2] }
fn cl_node(g: Low, c: int) -> int { return g.s.ar.d[c + 3] }
fn cl_kind(g: Low, c: int, i: int) -> int { return g.s.ar.d[c + CL_HEAD() + 4 * i] }
fn cl_get(g: Low, c: int, i: int) -> int { return g.s.ar.d[c + CL_HEAD() + 4 * i + 1] }
fn cl_ty(g: Low, c: int, i: int) -> int { return g.s.ar.d[c + CL_HEAD() + 4 * i + 2] }
fn cl_at(g: Low, c: int, i: int) -> int { return g.s.ar.d[c + CL_HEAD() + 4 * i + 3] }

fn cl_put(mut g: Low, c: int, i: int, kind: int, what: int, ty: int, n: int) {
    let at = c + CL_HEAD() + 4 * i
    g.s.ar.d[at] = kind
    g.s.ar.d[at + 1] = what
    g.s.ar.d[at + 2] = ty
    g.s.ar.d[at + 3] = n
}
// ty = 0: the type of the parameter
fn cl_val(mut f: Front, mut g: Low, c: int, i: int, v: int, ty: int, n: int) { cl_put(g, c, i, 1, v, if ty == 0 { cl_want(f, g, c, i) } else { ty }, n) }
fn cl_place(mut g: Low, c: int, i: int, p: int, n: int) { cl_put(g, c, i, 2, p, g.s.pl.ty.d[p], n) }

// The type of parameter i in this call
fn cl_want(mut f: Front, mut g: Low, c: int, i: int) -> int {
    let d = cl_d(g, c)
    let t = tl_at(f.ty, info(f, d, I_PARAMS()), i)
    if (f.ty.flags.d[t] & 3) == 0 { return t }
    return ty_subst(f.ty, t, fn_pars(f, d), cl_args(g, c))
}
fn cl_result(mut f: Front, mut g: Low, c: int) -> int {
    let d = cl_d(g, c)
    let t = fn_result(f, d)
    if (f.ty.flags.d[t] & 3) == 0 { return t }
    return ty_subst(f.ty, t, fn_pars(f, d), cl_args(g, c))
}

// A value as the receiver: a variable of its own when the function changes it
fn cl_self(mut f: Front, mut g: Low, c: int, v: int, ty: int, n: int) {
    if !param_mut(f, cl_d(g, c), 0) { cl_val(f, g, c, 0, v, ty, n) ; return }
    cl_place(g, c, 0, temp_place(f, g, v, ty, n), n)
}
// A value in a place that can change
fn temp_place(mut f: Front, mut g: Low, v: int, ty: int, n: int) -> int {
    let r = row(f, g, ty)
    let x = mem_temp(f, g, ty, n)
    let p = place_cur(g, cur_new(g, lay_parts(g, r)), r, ty)
    place_hold(g, p, x, 0, 0)
    place_put(g, p, mem_get(f, g, x, 0, v, ty, n))
    return p
}

// What parameter i becomes: x an expression of the program
fn cl_expr(mut f: Front, mut g: Low, c: int, i: int, x: int) {
    cl_argument(f, g, c, i, x, false)
}

fn cl_argument(mut f: Front, mut g: Low, c: int, i: int, x: int, written: bool) {
    if cl_lent(f, g, c, i) {
        let param = if written { cl_want(f, g, c, i) } else { 0 }
        cl_place(g, c, i, cl_changed(f, g, if f.ast.k.d[x] == N_MUT() { f.ast.a.d[x] } else { x }, param), x)
        return
    }
    let input = if i == 1 && g.s.lp.keys.n != 0 { private_key(g, x) } else { x }
    cl_val(f, g, c, i, ex(f, g, input), ty_after(f, g, x), x)
}
// Does the function get the place itself? A run whose elements may change is a value
fn cl_lent(mut f: Front, mut g: Low, c: int, i: int) -> bool { return lent_param(f, cl_d(g, c), i) }

// A place that a call changes; a value without a place gets a variable
fn cl_changed(mut f: Front, mut g: Low, x: int, param: int) -> int {
    let k = ty_kind(f, ty_after(f, g, x))
    let watch = param != 0 && (k == K_NOM() || k == K_TUPLE() || k == K_ARR())
    let p = if watch { field_target(f, g, x) } else { target(f, g, x) }
    if watch && g.dead == 0 && param != g.s.pl.ty.d[p] {
        // The callee can require more precise dimensions on entry or
        // return a less precise type to the caller's original place.
        dim_narrow(f, g, p, param, x, 0)
        if shape_conversion(f, param, g.s.pl.ty.d[p]) != 0 {
            ints_push(g.s.ext.written, p)
            ints_push(g.s.ext.written, 0 - param)
        }
    }
    if watch && g.dead == 0 && g.s.ext.sizes.n > 0 && (f.ty.flags.d[f.ast.ty.d[x]] & TF_PAR()) != 0 {
        ints_push(g.s.ext.written, p)
        ints_push(g.s.ext.written, x)
    }
    if g.s.pl.k.d[p] != PW_VAL() || place_mem(g, p) { return p }
    return temp_place(f, g, place_read(g, p), g.s.pl.ty.d[p], x)
}

// Values that were computed before something changes what they refer to
fn cl_keep(mut f: Front, mut g: Low, c: int, to: int) {
    for i in irange(0, to) {
        if cl_kind(g, c, i) == 1 {
            let v = cl_get(g, c, i)
            if v != no_val() { if holder(g, v) >= 0 { g.s.ar.d[c + CL_HEAD() + 4 * i + 1] = mem_snap(f, g, v, cl_ty(g, c, i), cl_at(g, c, i)) } }
        }
    }
}

// The arguments as they are written, then the defaults; me = the receiver of a method or 0.
// A place that is lent is looked up when the call starts: its indices are computed in their turn, the rest behind all other arguments
fn cl_list(mut f: Front, mut g: Low, c: int, me: int, list: int) {
    let np = cl_np(g, c)
    let count = list_len(f.ast, list)
    let base = g.s.kept.n
    let own = g.s.wk.n
    mut last = 0 - 1                    // the last argument that changes something
    for j in irange(0, count) { if arg_changes(f, g, f.ast.a.d[list_at(f.ast, list, j)]) { last = j } }
    if me != 0 && np > 0 {
        if last >= 0 && cl_lent(f, g, c, 0) { cl_late(f, g, c, 0, me) } else { cl_argument(f, g, c, 0, me, true) }
    }
    for k in irange(0, count) {
        let a = list_at(f.ast, list, k)
        let i = rnum(f.ast.rf.d[a])
        let x = f.ast.a.d[a]
        if rk(f.ast.rf.d[a]) == RK_FIELD() && i < np {
            if arg_changes(f, g, x) { cl_keep(f, g, c, np) }
            if k < last && cl_lent(f, g, c, i) { cl_late(f, g, c, i, x) } else { cl_argument(f, g, c, i, x, true) }
        }
    }
    let d = cl_d(g, c)
    for i in irange(if me != 0 { 1 } else { 0 }, np) {
        if cl_kind(g, c, i) == 0 {
            let y = f.ast.c.d[param_node(f, d, i)]
            if y == 0 { ice(f, g, "an argument is missing", cl_node(g, c)) ; cl_val(f, g, c, i, none_of(f, g, cl_want(f, g, c, i)), 0, 0) } else {
                g.m.pos = cl_node(g, c)
                let v = ex_of(f, g, d, cl_args(g, c), y)
                cl_val(f, g, c, i, v, cl_want(f, g, c, i), y)
            }
        }
    }
    if last < 0 { return }
    keep_use(g, own)
    for i in irange(0, np) { if cl_kind(g, c, i) == 3 { cl_argument(f, g, c, i, cl_get(g, c, i), true) } }
    g.s.kept.n = base
}
// Lending a place changes nothing by itself
fn arg_changes(f: Front, g: Low, x: int) -> bool { return changes_runs(g, if f.ast.k.d[x] == N_MUT() { f.ast.a.d[x] } else { x }) }
fn cl_late(mut f: Front, mut g: Low, c: int, i: int, x: int) {
    keep_index(f, g, if f.ast.k.d[x] == N_MUT() { f.ast.a.d[x] } else { x })
    cl_put(g, c, i, 3, x, 0, x)
}

// The expression y that belongs to declaration d (default of a parameter or field), with its types
fn ex_of(mut f: Front, mut g: Low, d: int, args: int, y: int) -> int {
    let a = act_new(f, g, d, args, 0, 0 - 1)
    g.s.ac.at.d[a] = g.m.pos
    let old = act_enter(g, a)
    let site = g.t.site
    g.t.site = 0
    let v = ex(f, g, y)
    g.t.site = site
    act_enter(g, old)
    return v
}

// The value of call n without its conversions, for a function that computes it (kv_body)
fn call_plain(mut f: Front, mut g: Low, n: int) -> int { return go_call(f, g, n, 0 - 1) }

// ---- calls in the program ---------------------------------------------------------------------------------------------------------
// The value of call n, or, d >= 0, sent there
fn go_call(mut f: Front, mut g: Low, n: int, d: int) -> int {
    let rf = f.ast.rf.d[n]
    let r = rk(rf)
    g.m.pos = n
    if r == RK_CALLVAL() { return value_call(f, g, n, d) }
    if r == RK_NEW() && is_lanes(f, ty_of(f, g, n)) { return gone(f, g, n, d, simd_new(f, g, n, ty_of(f, g, n))) }
    if r == RK_VARIANT() || r == RK_NEW() { return go_made(f, g, n, d, r, rnum(rf)) }
    if r == RK_TYPE() { return gone(f, g, n, d, ex_cast(f, g, n)) }
    if r == RK_BUILTIN() { return gone(f, g, n, d, ex_meta(f, g, n)) }
    if r != RK_DECL() && r != RK_METHOD() {
        // xs.iter() where the elements are asked for anyway: the checker has dropped it
        if rf == 0 && f.ast.k.d[f.ast.a.d[n]] == N_FIELD() { return gone(f, g, n, d, ex(f, g, f.ast.a.d[f.ast.a.d[n]])) }
        ice(f, g, "a call without a meaning", n)
        g.dead = 1
        return no_val()
    }
    let d0 = rnum(rf)
    if builtin_no(f, d0) == B_EMBED() || builtin_no(f, d0) == B_EMBED_TEXT() { return gone(f, g, n, d, kv_embed(f, g, n, builtin_no(f, d0) == B_EMBED_TEXT())) }
    if has_flag(f, d0, DF_COMPTIME()) && g.s.ext.consts.run == 0 { return gone(f, g, n, d, kv_comptime(f, g, n, d0)) }
    let xt = ctl(f, g, f.ast.xt.d[n])
    if f.de.own.d[d0] != 0 { if lang_no(f, f.de.own.d[d0]) == LANG_NAMED() { return apply_call(f, g, n, d, ty_head(f.ty, tl_at(f.ty, xt, 0))) } }
    let to = fn_real(f, g, d0, xt)
    if to < 0 { return gone(f, g, n, d, auto_call(f, g, n, d0, xt, to)) }
    let c = cl_open(f, g, to, g.s.real, n)
    let writes = g.s.ext.written.n
    cl_list(f, g, c, if r == RK_METHOD() { f.ast.a.d[callee(f, n)] } else { 0 }, f.ast.b.d[n])
    if g.s.ext.written.n == writes { return cl_go(f, g, c, d) }
    let v = cl_go(f, g, c, 0 - 1)
    dim_written(f, g, writes, n)
    return gone(f, g, n, d, v)
}
// A value that is there already goes to d, or back to the caller
fn gone(mut f: Front, mut g: Low, n: int, d: int, v: int) -> int {
    if d < 0 { return v }
    leave(f, g, d, v, ty_made(f, g, n), n)
    return no_val()
}

// Whose code is called: a function of a trait becomes the one of the type. g.s.real = its types; below 0: IMPL_*, -100 = none
fn fn_real(mut f: Front, mut g: Low, d: int, xt: int) -> int {
    g.s.real = xt
    let own = f.de.own.d[d]
    if own == 0 { return d }
    if f.de.kind.d[own] != D_TRAIT() { return d }
    g.s.out.n = 0
    let to = trait_call(f, d, xt, g.s.out)
    if to > 0 { g.s.real = g.s.out.d[0] ; return to }
    return if to == 0 { 0 - 100 } else { to }
}

// Closure n as a value: which variables it keeps
fn closure_thing(mut f: Front, mut g: Low, n: int) -> int {
    let list = f.ast.xt.d[n]
    let changed = assigned_list(g, n)
    if changed != 0 { ints_push(g.s.lp.muts, n) ; ints_push(g.s.lp.muts, g.s.act) }
    // A variable that may change later is kept as it is now, unless the closure is what changes it
    let w = g.w.n
    for i in irange(0, list_len(f.ast, list)) {
        let v = list_at(f.ast, list, i)
        if f.lo.mu.d[v] == 1 && !in_list(g, changed, v) {
            let r = var_row(f, g, v)
            let p = g.s.vr.pl.d[r]
            if p >= 0 {
                if g.s.pl.k.d[p] != PW_VAL() {
                    let ty = g.s.vr.ty.d[r]
                    let u = mem_snap(f, g, place_get(f, g, p, n), ty, n)
                    ints_push(g.w, v)
                    ints_push(g.w, var_extra(g, ty, place_val(g, u, g.s.pl.row.d[p], ty)))
                }
            }
        }
    }
    let count = (g.w.n - w) / 2
    mut s = 0
    if count > 0 {
        s = ints_push(g.s.caps, count)
        for k in irange(w, g.w.n) { ints_push(g.s.caps, g.w.d[k]) }
    }
    g.w.n = w
    return thing_new(g, CT_CLOSURE(), n, g.s.act, s)
}
fn in_list(g: Low, list: int, v: int) -> bool {
    if list == 0 { return false }
    for i in irange(0, g.s.fa.pool.d[list]) { if g.s.fa.pool.d[list + 1 + i] == v { return true } }
    return false
}

// f(x) where f is a value
fn value_call(mut f: Front, mut g: Low, n: int, d: int) -> int {
    let e = f.ast.a.d[n]
    let v = ex(f, g, e)
    let fty = ty_after(f, g, e)
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    if g.dead == 1 { return if d < 0 { none_of(f, g, ty_made(f, g, n)) } else { no_val() } }
    // Arguments in a record like that of a function
    let writes = g.s.ext.written.n
    let c = ints_push(g.s.ar, 0)
    ints_push(g.s.ar, 0)
    ints_push(g.s.ar, count)
    ints_push(g.s.ar, n)
    for j in irange(0, 4 * count) { ints_push(g.s.ar, 0) }
    for i in irange(0, count) {
        let y = f.ast.a.d[list_at(f.ast, list, i)]
        if arg_changes(f, g, y) { cl_keep(f, g, c, i) }
        let want = ty_head(f.ty, tl_at(f.ty, f.ty.a.d[fty], i))
        if ty_kind(f, want) == K_MUT() {
            let own = f.ast.k.d[y] != N_MUT() && ty_kind(f, ty_after(f, g, y)) == K_MUT()
            cl_place(g, c, i, if own { place_given(f, g, ex(f, g, y), ty_after(f, g, y)) } else { cl_changed(f, g, if f.ast.k.d[y] == N_MUT() { f.ast.a.d[y] } else { y }, f.ty.a.d[want]) }, y)
        }
        else { cl_val(f, g, c, i, ex(f, g, y), ty_after(f, g, y), y) }
    }
    if ty_kind(f, fty) == K_DFN() {
        let out = dyn_call(f, g, n, v, fty, c)
        dim_written(f, g, writes, n)
        return gone(f, g, n, d, out)
    }
    let x = part(g, v, 0)
    if g.dead == 0 && !is_thing(x) { ice(f, g, "a function that is not known", n) ; g.dead = 1 }
    if g.dead == 1 { g.s.ext.written.n = writes ; g.s.ar.n = c ; return if d < 0 { none_of(f, g, ty_made(f, g, n)) } else { no_val() } }
    let t = thing_row(x)
    if g.s.ext.written.n == writes { return thing_call(f, g, n, t, g.th.k.d[t], c, d) }
    let out = thing_call(f, g, n, t, g.th.k.d[t], c, 0 - 1)
    dim_written(f, g, writes, n)
    return gone(f, g, n, d, out)
}

// Calls thing t with the arguments of record c, which is taken off
fn thing_call(mut f: Front, mut g: Low, n: int, t: int, k: int, c: int, d: int) -> int {
    let a = g.th.a.d[t]
    if k == CT_CLOSURE() { return closure_call(f, g, n, t, c, d) }
    if k == CT_DYN() { return gone(f, g, n, d, dyn_call(f, g, n, a, g.th.b.d[t], c)) }
    if k == CT_BORROWED() {
        let result = cl_address(f, g, c, g.th.b.d[t], part(g, a, 0), part(g, a, 1), CM_NONE(), 0 - 1)
        return gone(f, g, n, d, result)
    }
    if k == CT_ROUND() {
        let vt = cl_ty(g, c, 0)
        let v = if cl_kind(g, c, 0) == 2 { cl_get(g, c, 0) } else { place_val(g, cl_get(g, c, 0), row(f, g, vt), vt) }
        let lent = cl_kind(g, c, 0) == 2
        g.s.ar.n = c
        return go_round(f, g, a, v, lent, d)
    }
    if k == CT_FN() {
        let to = fn_real(f, g, a, g.th.b.d[t])
        if to < 0 { return gone(f, g, n, d, auto_values(f, g, n, a, g.th.b.d[t], to, c)) }
        sig(f, to)
        g.s.ar.d[c] = to
        g.s.ar.d[c + 1] = g.s.real
        return cl_go(f, g, c, d)
    }
    if k == CT_VARIANT() {
        let i = g.th.b.d[t]
        let p = if i >= 0 { make_variant(f, g, a, i, n) } else { make_new(f, g, row(f, g, a), a, n) }
        for j in irange(0, cl_np(g, c)) { make_field(f, g, p, j, cl_get(g, c, j), cl_ty(g, c, j), n) }
        let w = make_val(g, p)
        g.s.ar.n = c
        if i < 0 { return gone(f, g, n, d, w) }
        if d < 0 { return variant_value(f, g, a, i, w) }
        leave_variant(f, g, d, a, i, w, n)
        return no_val()
    }
    let m = low_err(f, g, 512, n)
    say(f, "which function is called here is decided while the program runs")
    why(f, m, f.ast.at.d[n])
    say(f, "a value of type `fn` is known while compiling; one that is chosen by an `if` or stored must have the type `dyn fn`")
    g.s.ar.n = c
    g.dead = 1
    return if d < 0 { none_of(f, g, ty_made(f, g, n)) } else { no_val() }
}

// Part i of the value that is made at p. A resource goes in when all parts are evaluated: Log(file, size(file)) looks at it once more
// later: a part behind this one changes something
fn make_soon(mut f: Front, mut g: Low, p: int, i: int, v0: int, ty: int, n: int, later: bool) {
    if g.dead == 1 || v0 == no_val() || !has_entry(f, g, ty, 0) { make_field(f, g, p, i, v0, ty, n) ; return }
    let v = if later { mem_snap(f, g, v0, ty, n) } else { v0 }
    ints_push(g.s.w2, i)
    ints_push(g.s.w2, v)
    ints_push(g.s.w2, ty)
    ints_push(g.s.w2, n)
}
fn make_late(mut f: Front, mut g: Low, p: int, from: int) {
    mut at = from
    let to = g.s.w2.n
    while at < to {
        make_field(f, g, p, g.s.w2.d[at], g.s.w2.d[at + 1], g.s.w2.d[at + 2], g.s.w2.d[at + 3])
        at += 4
    }
    g.s.w2.n = from
}

// ---- structures and variants ----------------------------------------------------------------------------------------------------------
fn go_made(mut f: Front, mut g: Low, n: int, d: int, r: int, i: int) -> int {
    let ty = ty_of(f, g, n)
    let list = f.ast.b.d[n]
    let decl = f.ty.a.d[ty]
    sig(f, decl)
    let rw = row(f, g, ty)
    if decl == f.lang.d[LANG_PARTIAL()] {
        let made = ty_arg(f, ty, 0)
        return gone(f, g, n, d, partial_new(f, g, ty, if is_enum_ty(f, made) { 0 - 1 } else { 0 }, n))
    }
    let one = r == RK_NEW()
    let first = if one { info(f, decl, I_FIELDS()) } else { f.de.pool.d[variant_rec(f, decl, i) + VI_FIELDS()] }
    let nf = if one { info(f, decl, I_NFIELDS()) } else { f.de.pool.d[variant_rec(f, decl, i) + VI_NFIELDS()] }
    let p = if one { make_new(f, g, rw, ty, n) } else { make_variant(f, g, ty, i, n) }
    let w = g.s.w2.n
    for k in irange(0, nf) { ints_push(g.s.w2, 0) }
    mut rest = 0 - 1
    mut over = no_val()
    // The slot belongs to a default field of this channel. A channel
    // created while evaluating its capacity must not take that slot.
    let bind = g.s.me.rings.bind
    if bind != 0 && decl == f.lang.d[LANG_CHANNEL()] { g.s.me.rings.bind = 0 }
    for j in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, j)
        if f.ast.c.d[a] == 1 {
            rest = pl(f, g, f.ast.a.d[a])
            // What the parts behind it change does not reach it any more
            mut late = false
            for q in irange(j + 1, list_len(f.ast, list)) { if arg_changes(f, g, f.ast.a.d[list_at(f.ast, list, q)]) { late = true } }
            if late && g.dead == 0 { rest = place_val(g, mem_snap(f, g, place_get(f, g, rest, f.ast.a.d[a]), ty, f.ast.a.d[a]), rw, ty) }
        } else {
            let x = rnum(f.ast.rf.d[a])
            let v = ex(f, g, f.ast.a.d[a])
            if v != no_val() && ty_kind(f, ty_after(f, g, f.ast.a.d[a])) == K_PTR() { if holder(g, v) >= 0 { over = v } }
            if x < nf {
                let vty = ty_after(f, g, f.ast.a.d[a])
                mut later = false
                if has_entry(f, g, vty, 0) { for q in irange(j + 1, list_len(f.ast, list)) { if arg_changes(f, g, f.ast.a.d[list_at(f.ast, list, q)]) { later = true } } }
                make_soon(f, g, p, x, v, vty, f.ast.a.d[a], later)
                g.s.w2.d[w + x] = 1
            }
        }
    }
    make_late(f, g, p, w + nf)
    g.s.me.rings.bind = bind
    for k in irange(0, nf) {
        if g.s.w2.d[w + k] == 0 && g.dead == 0 {
            let fty = g.l.f.ty.d[g.l.r.fs.d[g.s.pl.row.d[p]] + k]
            if rest >= 0 { make_field(f, g, p, k, place_get(f, g, part_place(f, g, rest, k), n), fty, n) }
            else { g.m.pos = n ; make_field(f, g, p, k, ex_of(f, g, decl, f.ty.b.d[ty], f.de.pool.d[first + k * FI_SIZE() + FI_DEFAULT()]), fty, n) }
        }
    }
    g.s.w2.n = w
    mut whole = if g.dead == 1 { no_val() } else { make_val(g, p) }
    if g.dead == 1 { return if d < 0 { none_of(f, g, ty) } else { no_val() } }
    if one && decl == lang_of(f, LANG_LIST()) && over != no_val() {
        // List(ptr: mem.ptr(xs), len: n, cap: 0), as Tensor.over makes it: a second name for what the owner of xs has, or a view sees
        hold_list(g, whole, over)
        whole = mem_let(f, g, whole, ty, MK_TEMP(), n, 0)
    }
    if one {
        // The sizes that the type names are compared where every tensor is made: a shape may come from outside
        if decl == f.lang.d[LANG_TENSOR()] { conv_shape(f, g, whole, ty, ty, n) }
        else if f.ty.b.d[ty] != 0 { dim_struct(f, g, ty, p, n) }
        if g.dead == 1 { return if d < 0 { none_of(f, g, ty) } else { no_val() } }
        if struct_says(f, g, ty, 3) { struct_test(f, g, place_val(g, whole, rw, ty), n, 3) }
        if g.dead == 1 { return if d < 0 { none_of(f, g, ty) } else { no_val() } }
        return gone(f, g, n, d, whole)
    }
    if d < 0 { return variant_value(f, g, ty, i, whole) }
    leave_variant(f, g, d, ty, i, whole, n)
    return no_val()
}

// int(x), f32(x): checked conversions that the author wrote
fn ex_cast(mut f: Front, mut g: Low, n: int) -> int {
    let x = f.ast.a.d[list_at(f.ast, f.ast.b.d[n], 0)]
    let from = ty_after(f, g, x)
    let to = ty_of(f, g, n)
    let v = ex(f, g, x)
    if g.dead == 1 { return none_of(f, g, to) }
    if is_enum_ty(f, from) { return val1(g, num_conv(f, g, n, TY_INT(), to, enum_number(f, g, v, from))) }
    return val1(g, cast_num(f, g, n, from, to, part(g, v, 0)))
}
fn cast_num(mut f: Front, mut g: Low, n: int, from: int, to: int, a: int) -> int {
    if to != TY_CHAR() || from == TY_CHAR() { return num_conv(f, g, n, from, to, a) }
    // Every number below 0x110000 that is no half of a surrogate pair
    let x = widen(g, from, a)
    if chk_wanted(f, g, n, K_CONV()) {
        let site = site_at(f, g, K_CONV(), n)
        must(g, icmp(g, C_ULT(), T_I64(), x, num(g, 1114112)), site)
        must(g, icmp(g, C_UGE(), T_I64(), iop(g, O_SUB(), T_I64(), x, num(g, 55296)), num(g, 2048)), site)
    }
    return iun(g, O_TRUNC(), T_I32(), x)
}
// The number of an enum value as the program declared it
fn enum_number(mut f: Front, mut g: Low, v: int, ty: int) -> int { return tag_part(g, place_val(g, v, row(f, g, ty), ty)) }

// ---- expansion --------------------------------------------------------------------------------------------------------------------------------
// Is something in this call known only while compiling?
// Are functions as arguments the only reason for an expansion? See stored_fn
fn cl_stores(mut f: Front, mut g: Low, c: int) -> bool {
    for i in irange(0, cl_np(g, c)) {
        let t = ty_head(f.ty, cl_ty(g, c, i))
        if (row_of_bits(f, g, t) & LB_CT()) != 0 && (f.ty.kind.d[t] != K_FN() || cl_kind(g, c, i) != 1) { return false }
    }
    return (row_of_bits(f, g, cl_result(f, g, c)) & LB_CT()) == 0
}
fn cl_must(mut f: Front, mut g: Low, c: int) -> bool {
    for i in irange(0, cl_np(g, c)) { if (row_of_bits(f, g, cl_ty(g, c, i)) & LB_CT()) != 0 { return true } }
    return (row_of_bits(f, g, cl_result(f, g, c)) & LB_CT()) != 0
}

// Is the body walked here, or is the function called?
// Does d with these types run already? With other types (a chain inside of a chain) it is another function, which has an end
fn itself_again(g: Low, d: int, args: int) -> bool {
    if g.s.ist.d.d[g.s.ist.now] == d && g.s.ist.args.d[g.s.ist.now] == args { return true }
    mut a = g.s.act
    while a >= 0 {
        if g.s.ac.d.d[a] == d && g.s.ac.args.d[a] == args && g.s.ac.clo.d[a] == 0 { return true }
        // A closure belongs to the function in which it is written, and not to the one that calls it
        a = if g.s.ac.clo.d[a] != 0 { g.s.ac.up.d[a] } else { g.s.ac.from.d[a] }
    }
    return false
}
fn cl_expand_wanted(mut f: Front, mut g: Low, c: int) -> bool {
    let d = cl_d(g, c)
    if !has_body(f, d) || is_script(f, d) { return false }
    let must_be = cl_must(f, g, c)
    if must_be && itself_again(g, d, cl_args(g, c)) && has_sign(g, g.s.ist.now) && cl_stores(f, g, c) { return false }
    let deep = if g.s.act >= 0 { g.s.ac.depth.d[g.s.act] } else { 0 }
    let made = g.s.ist.spent
    if !must_be {
        if has_flag(f, d, DF_COLD()) || deep >= 24 || made > 50000 || g.s.ist.whole == 1 { return false }
        if !has_flag(f, d, DF_INLINE()) {
            scan_need(f, g, d)
            if g.s.fa.size.d[d] > 40 { return false }
        }
        return d != g.s.ist.d.d[g.s.ist.now] && act_count(g, d, 1) == 0 && !lent_addr(f, g, d)
    }
    if act_count(g, d, 9) >= 8 && !args_shrink(g, d) || deep > 200 || made > 400000 {
        let m = low_err(f, g, 513, cl_node(g, c))
        say_name(f, f.de.name.d[d])
        say(f, " calls itself with a function as an argument, so its code would never end")
        why(f, m, f.ast.at.d[cl_node(g, c)])
        say(f, "give the parameter the type `dyn fn(..)`: then one function serves all calls")
        g.dead = 1
    }
    return true
}
// Does d take the address of a parameter that may stand for a variable in registers?
fn lent_addr(mut f: Front, mut g: Low, d: int) -> bool {
    scan_need(f, g, d)
    for i in irange(0, info(f, d, I_NPAR())) { if has_addr(g, info(f, d, I_LOCALS()) + i) { return true } }
    return false
}
// How often declaration d is being expanded around this place, at most `most`
fn act_count(g: Low, d: int, most: int) -> int {
    mut a = g.s.act
    mut k = 0
    while a >= 0 && k < most {
        if g.s.ac.d.d[a] == d && g.s.ac.clo.d[a] == 0 { k += 1 }
        a = g.s.ac.from.d[a]
    }
    return k
}
// The same step many times in one chain is no recursion: its types differ from one to the next
fn args_shrink(g: Low, d: int) -> bool {
    mut a = g.s.act
    mut last = 0
    mut k = 0
    while a >= 0 && k < 9 {
        if g.s.ac.d.d[a] == d && g.s.ac.clo.d[a] == 0 {
            if g.s.ac.args.d[a] == last { return false }
            last = g.s.ac.args.d[a]
            k += 1
        }
        a = g.s.ac.from.d[a]
    }
    return true
}

// Scalars and small records need no memory trace. Compare their slots,
// not the values in them: equal numbers can stand in different fields.
fn same_storage(g: Low, p: int, q: int) -> bool {
    let kind = g.s.pl.k.d[p]
    if kind != g.s.pl.k.d[q] { return false }
    let r = g.s.pl.row.d[p]
    let s = g.s.pl.row.d[q]
    if kind == PW_CUR() {
        for i in irange(0, lay_parts(g, r)) {
            for j in irange(0, lay_parts(g, s)) {
                if part_index(g, p, i) == part_index(g, q, j) { return true }
            }
        }
    }
    if kind != PW_MEM() || g.s.pl.a.d[p] != g.s.pl.a.d[q] || g.s.pl.b.d[p] != g.s.pl.b.d[q] { return false }
    if g.s.pl.m.d[p] >= 0 || g.s.pl.m.d[q] >= 0 || ((g.s.pl.fl.d[p] ^ g.s.pl.fl.d[q]) & 240) != 0 { return false }
    let a = g.s.pl.c.d[p]
    let b = g.s.pl.c.d[q]
    return g.l.r.size.d[r] > 0 && g.l.r.size.d[s] > 0 && a < b + g.l.r.size.d[s] && b < a + g.l.r.size.d[r]
}

// For non-expanded calls flowexcl.r already checks traced arguments.
fn args_twice(mut f: Front, mut g: Low, c: int, n: int, expanded: bool) {
    if g.t.pass != 1 || pkg_of(f, cl_d(g, c)) != 0 { return }
    for i in irange(1, cl_np(g, c)) {
        if cl_kind(g, c, i) != 2 { continue }
        let p = cl_get(g, c, i)
        for j in irange(0, i) {
            if cl_kind(g, c, j) != 2 { continue }
            let q = cl_get(g, c, j)
            if g.s.pl.who.d[p] < 0 || g.s.pl.who.d[q] < 0 || !expanded {
                if same_storage(g, p, q) { twice_say(f, n) ; return }
                continue
            }
            let a = lent_base(g, g.s.pl.who.d[p], g.s.pl.path.d[p])
            let b = lent_base(g, g.s.pl.who.d[q], g.s.pl.path.d[q])
            if !ax_overlap(g.t, a, b) { continue }
            if g.s.pl.who.d[p] >= MT_ALIAS() && g.s.pl.who.d[q] >= MT_ALIAS() { if ax_apart(g.t, g.t.iv.afirst.d[g.t.inst], g.s.pl.who.d[p] - MT_ALIAS(), g.s.pl.who.d[q] - MT_ALIAS()) { continue } }
            twice_say(f, n)
            return
        }
    }
}

// Carries the call out: its value, or no_val when it went to d
fn cl_go(mut f: Front, mut g: Low, c: int, d: int) -> int {
    let n = cl_node(g, c)
    if g.dead == 0 { given_test(f, g, c) }
    let expand = if g.dead == 1 { false } else { cl_expand_wanted(f, g, c) }
    let ty = cl_result(f, g, c)
    if g.dead == 1 {
        g.s.ar.n = c
        return if d < 0 { none_of(f, g, ty) } else { no_val() }
    }
    let cd = cl_d(g, c)
    if n > 0 && n == g.s.lp.fill && g.s.act == g.s.lp.filler && cd == rnum(f.ast.rf.d[n]) {
        fill_push(f, g, c)
        g.s.ar.n = c
        if d >= 0 { leave(f, g, d, no_val(), ty, n) }
        return no_val()
    }
    if pkg_of(f, cd) == 1 && f.de.own.d[cd] == 0 && name_is(f.nm, f.de.name.d[cd], "keep") && in_module(f, cd, "gpu") && cl_np(g, c) == 1 {
        let p0 = if cl_kind(g, c, 0) == 2 { cl_get(g, c, 0) } else { place_val(g, cl_get(g, c, 0), row(f, g, cl_ty(g, c, 0)), cl_ty(g, c, 0)) }
        gpu_keep_emit(f, g, p0, 0)
        g.s.ar.n = c
        if d < 0 { return no_val() }
        leave(f, g, d, no_val(), ty, n)
        return no_val()
    }
    if cl_np(g, c) > 1 && g.dead == 0 { args_twice(f, g, c, n, expand) }
    if expand { return cl_expand(f, g, c, d, ty) }
    let raw = builtin_no(f, cl_d(g, c))
    let v = if raw != 0 { prim_go(f, g, n, raw, c) } else { cl_emit(f, g, c) }
    g.s.ar.n = c
    if d < 0 { return v }
    leave(f, g, d, v, ty, n)
    return no_val()
}

// Where the result of an expansion goes: d, a join of its own when the value is wanted here, or the place behind it
fn exp_dest(mut f: Front, mut g: Low, d: int, ty: int, n: int) -> int {
    if d > 0 { return d }
    if d == 0 { return dest_new(g, DK_JOIN(), join_open(g, 0), 0 - 1, 0) }
    return dest_join(f, g, ty, n)
}
fn exp_close(mut g: Low, d: int, own: int) -> int {
    if d > 0 { g.dead = 1 ; return no_val() }
    let v = dest_close(g, own)
    return if d == 0 { no_val() } else { v }
}

fn cl_expand(mut f: Front, mut g: Low, c: int, d: int, ty: int) -> int {
    let n = cl_node(g, c)
    let d0 = cl_d(g, c)
    let own = exp_dest(f, g, d, ty, n)
    let a = act_new(f, g, d0, cl_args(g, c), 0, 0 - 1)
    g.s.ac.at.d[a] = n
    let body = dec(f.ast, f.de.node.d[d0], R_BODY())
    scan_need(f, g, d0)
    g.s.ist.spent += g.s.fa.size.d[d0]
    let site = g.t.site
    if site == 0 { g.t.site = n }
    let keep = changes_runs(g, body)
    // The names for `mut` places begin when all other arguments are there: xs.push(xs[0])
    for i in irange(0, cl_np(g, c)) { if cl_kind(g, c, i) != 2 { par_bind(f, g, a, i, c, keep) } }
    for j in irange(0, cl_np(g, c)) { if cl_kind(g, c, j) == 2 { par_bind(f, g, a, j, c, keep) } }
    g.s.ar.n = c
    let level = g.s.ends.n
    g.s.ac.ret.d[a] = dest_new(g, DK_EXIT(), level, 0, own)
    if bounds_places(f, d0) { uses_open(f, g, d0) }
    if starts_tasks(f, g, d0, body) && !holds_task(f, g, ty) { tasks_open(g, num(g, MAX64())) }
    g.s.ac.rty.d[a] = ty
    let old = act_enter(g, a)
    let out = g.s.ac.ret.d[a]
    let what = clause_enter(f, g, d0)
    go(f, g, body, g.s.ac.ret.d[a])
    clause_leave(f, g, d0, what, out)
    act_enter(g, old)
    g.s.ends.n = level
    g.t.site = site
    return exp_close(g, d, own)
}

// Parameter i of activation a: a second name for the place of the caller, or the value itself. keep: the body changes something, so the
// value is a variable of its own for the trace
fn par_bind(mut f: Front, mut g: Low, a: int, i: int, c: int, keep: bool) {
    let r = g.s.ac.base.d[a] + i
    let ty = cl_ty(g, c, i)
    let x = cl_get(g, c, i)
    let n = cl_at(g, c, i)
    g.s.vr.ty.d[r] = ty
    if cl_kind(g, c, i) == 2 { ints_set(g.s.vr.pl, r, place_excl(f, g, x, n)) ; return }
    // A resource that is only lent stays where it is: a variable of its own would take it over
    g.s.me.reads = 1
    let v = if keep && !has_entry(f, g, ty, 0) { mem_let(f, g, x, ty, MK_TEMP(), n, 0) } else { x }
    g.s.me.reads = 0
    let p = place_val(g, v, row(f, g, ty), ty)
    // A read sees the value at the time of the call. If the callee ends
    // up taking a resource, the move must clear the caller's place.
    if v != no_val() && src_of(g, v) > 0 && has_entry(f, g, ty, 0) {
        let from = src_of(g, v)
        if g.s.pl.ty.d[from] == ty && g.s.pl.who.d[from] == holder(g, v) && g.s.pl.path.d[from] == hold_path(g, v) {
            g.s.pl.b.d[p] = from
        }
    }
    g.s.vr.pl.d[r] = p
}

fn closure_call(mut f: Front, mut g: Low, n: int, t: int, c: int, d: int) -> int {
    let node = g.th.a.d[t]
    let up = g.th.b.d[t]
    let q = f.ast.d.d[node]
    let before = act_enter(g, up)
    let ct = cty(f, g, f.lo.ty.d[q])
    let ty = ty_head(f.ty, f.ty.b.d[ct])
    act_enter(g, before)
    if act_nested(g, node) >= 8 {
        low_err(f, g, 513, node)
        say(f, "this closure calls itself, so its code would never end; make it a function")
        g.dead = 1
        g.s.ar.n = c
        return if d < 0 { none_of(f, g, ty) } else { no_val() }
    }
    if g.s.ext.env.apart == 1 && g.dead == 0 { if apart_wanted(f, g, t, c, ty) { return gone(f, g, n, d, apart_call(f, g, n, t, c)) } }
    let own = exp_dest(f, g, d, ty, n)
    let a = act_new(f, g, g.s.ac.d.d[up], g.s.ac.args.d[up], node, up)
    g.s.ac.snap.d[a] = g.th.c.d[t]
    g.s.ac.at.d[a] = n
    let site = g.t.site
    let body = f.ast.c.d[node]
    // The body stands in the function that is made: its events are reported where they are
    g.t.site = if g.s.ac.depth.d[up] == 0 { 0 } else { site }
    let old = act_enter(g, a)
    let mark = g.s.pmut
    closure_params(f, g, f.ast.a.d[node], c, changes_runs(g, body))
    g.s.pmut = 0
    g.s.ar.n = c
    g.s.ac.ret.d[a] = dest_new(g, DK_EXIT(), g.s.ends.n, 0, own)
    g.s.ac.rty.d[a] = ty
    if ty == TY_UNIT() { go(f, g, body, 0) ; leave_empty(f, g, g.s.ac.ret.d[a], n) }
    else { go(f, g, body, g.s.ac.ret.d[a]) }
    g.s.pmut = mark
    act_enter(g, old)
    g.t.site = site
    return exp_close(g, d, own)
}
fn closure_params(mut f: Front, mut g: Low, ps: int, c: int, keep: bool) {
    for i in irange(0, cl_np(g, c)) {
        let pat = f.ast.a.d[list_at(f.ast, ps, i)]
        let ty = cl_ty(g, c, i)
        g.s.pmut = b2i(cl_kind(g, c, i) == 2)
        if g.s.pmut == 1 { pat_take(f, g, pat, cl_get(g, c, i)) } else {
            g.s.me.reads = 1
            let v = if keep && !has_entry(f, g, ty, 0) { mem_let(f, g, cl_get(g, c, i), ty, MK_TEMP(), cl_at(g, c, i), 0) } else { cl_get(g, c, i) }
            g.s.me.reads = 0
            pat_take(f, g, pat, place_val(g, v, row(f, g, ty), ty))
        }
    }
}
fn act_nested(g: Low, node: int) -> int {
    mut a = g.s.act
    mut k = 0
    while a >= 0 && k < 9 {
        if g.s.ac.clo.d[a] == node { k += 1 }
        a = g.s.ac.from.d[a]
    }
    return k
}

// A function of the library or of the program with values that are there already
fn call_with(mut f: Front, mut g: Low, d: int, args: int, a: int, ta: int, b: int, tb: int) -> int {
    let n = g.m.pos
    let c = cl_open(f, g, d, args, n)
    if cl_np(g, c) > 0 { cl_self(f, g, c, a, ta, n) }
    if cl_np(g, c) > 1 { cl_val(f, g, c, 1, b, tb, n) }
    return cl_go(f, g, c, 0 - 1)
}

// a op b through a trait; b = 0: one operand
fn op_call(mut f: Front, mut g: Low, n: int, a: int, b: int) -> int {
    let d0 = rnum(f.ast.rf.d[n])
    let to = fn_real(f, g, d0, ctl(f, g, f.ast.xt.d[n]))
    let args = g.s.real
    let op = if f.ast.k.d[n] == N_BIN() { f.ast.a.d[n] } else { 0 }
    g.m.pos = n
    if to < 0 {
        // The machine does it: generic code with a number
        let ta = ty_after(f, g, a)
        mut x = ex(f, g, a)
        if b == 0 { return val1(g, ar_neg(f, g, n, ta, part(g, x, 0))) }
        if changes_runs(g, b) { x = mem_snap(f, g, x, ta, a) }
        return op_machine(f, g, n, op, ta, x, ex(f, g, b))
    }
    let c = cl_open(f, g, to, args, n)
    cl_expr(f, g, c, 0, a)
    if b != 0 {
        if changes_runs(g, b) { cl_keep(f, g, c, 1) }
        cl_expr(f, g, c, 1, b)
    }
    let rt = cl_result(f, g, c)
    let r = cl_go(f, g, c, 0 - 1)
    if g.dead == 1 { return r }
    if op == OP_NE() { return val1(g, logic_not(g, part(g, r, 0))) }
    if op >= OP_LT() && op <= OP_GE() && rt != TY_BOOL() { return val1(g, icmp(g, op_cond(op), T_I64(), order_number(f, g, r, rt), num(g, 0))) }
    return r
}

fn op_machine(mut f: Front, mut g: Low, n: int, op: int, ty: int, x: int, y: int) -> int {
    if g.dead == 1 { return val1(g, 0 - 1) }
    if op >= OP_EQ() && op <= OP_GE() { return val1(g, compare(f, g, op, ty, x, ty, y, n)) }
    let short = is_int_ty(ty) && ty != TY_INT() && ty != TY_U64()
    if short && op <= OP_REM() { return val1(g, narrow(f, g, n, ty, ar_bin(f, g, n, op, TY_INT(), widen(g, ty, part(g, x, 0)), widen(g, ty, part(g, y, 0))), false)) }
    return val1(g, ar_bin(f, g, n, op, ty, part(g, x, 0), part(g, y, 0)))
}

// x[i] through a trait: the place it names, or the value it gives
fn index_place(mut f: Front, mut g: Low, n: int) -> int {
    let to = fn_real(f, g, rnum(f.ast.rf.d[n]), ctl(f, g, f.ast.xt.d[n]))
    if to < 0 { ice(f, g, "an index without a function", n) ; g.dead = 1 ; return place_val(g, none_of(f, g, ty_of(f, g, n)), row_of(f, g, n), ty_of(f, g, n)) }
    let c = index_open(f, g, n, to)
    let ty = cl_result(f, g, c)
    let v = cl_go(f, g, c, 0 - 1)
    return pl_through(f, g, place_val(g, if g.dead == 1 { none_of(f, g, ty) } else { v }, row(f, g, ty), ty))
}
fn index_open(mut f: Front, mut g: Low, n: int, to: int) -> int {
    let c = cl_open(f, g, to, g.s.real, n)
    cl_expr(f, g, c, 0, f.ast.a.d[n])
    let list = f.ast.b.d[n]
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        if changes_runs(g, x) { cl_keep(f, g, c, 1 + i) }
        if 1 + i < cl_np(g, c) { if f.ast.k.d[x] == N_FROMEND() { index_end(f, g, c, 1 + i, x) } else { cl_expr(f, g, c, 1 + i, x) } }
    }
    return c
}
// ^i in the index of a container: its length, asked behind the index expression, without i
fn index_end(mut f: Front, mut g: Low, c: int, i: int, x: int) {
    let e = f.ast.a.d[x]
    let by = widen(g, ty_after(f, g, e), part(g, ex(f, g, e), 0))
    let ty = cl_ty(g, c, 0)
    let len = method_value(f, g, ty, "len", if g.dead == 1 { 0 } else if cl_kind(g, c, 0) == 2 { place_read(g, cl_get(g, c, 0)) } else { cl_get(g, c, 0) }, x)
    cl_val(f, g, c, i, val1(g, if g.dead == 1 { 0 - 1 } else { iop(g, O_SUB(), T_I64(), part(g, len, 0), by) }), TY_INT(), x)
}
// The value of the method `name` without arguments of v, a value of type ty; v = 0 and nothing given: a function of the type
fn method_value(mut f: Front, mut g: Low, ty: int, name: str, v: int, n: int) -> int {
    if g.dead == 1 { return val_new(g, 1) }
    if method_find(f, ty, name_of_str(f.nm, name), g.s.out) != 1 { ice(f, g, "a container without a method it needs", n) ; g.dead = 1 ; return val_new(g, 1) }
    g.m.pos = n
    return call_with(f, g, g.s.out.d[0], g.s.out.d[1], v, ty, 0, 0)
}

// {k: v, ...}: an empty Map, and the pairs in their order
fn ex_map(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    let v = method_value(f, g, ty, "new", 0, n)
    if g.dead == 1 { return none_of(f, g, ty) }
    let w = temp_place(f, g, v, ty, n)
    let list = f.ast.a.d[n]
    for i in irange(0, list_len(f.ast, list)) {
        let p = list_at(f.ast, list, i)
        if g.dead == 0 && method_find(f, ty, name_of_str(f.nm, "insert"), g.s.out) == 1 {
            let c = cl_open(f, g, g.s.out.d[0], g.s.out.d[1], p)
            cl_place(g, c, 0, w, n)
            cl_expr(f, g, c, 1, f.ast.a.d[p])
            if changes_runs(g, f.ast.b.d[p]) { cl_keep(f, g, c, 2) }
            cl_expr(f, g, c, 2, f.ast.b.d[p])
            cl_go(f, g, c, 0)
        }
    }
    return place_get(f, g, w, n)
}
