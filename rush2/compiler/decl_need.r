// What generic bodies need of their parameters without saying so: Eq Ord Hash Show Copy have no written bounds (spec 2.4), and the types
// of fields in `for f in fields(T)` have none at all (docs/consts.md 3).
//
// While a body is checked, every use of such a trait on a type parameter is recorded with its position. Calls of generic functions are recorded
// as well, with the types that are put in. When all bodies are done, the calls are followed from the functions that have no parameters:
// each instance (function, types) is looked at once, and a type that lacks what the body needs is an error at the call, with the line that needs it.

fn field_par(mut f: Front, ty: int) -> int {
    let p = par_new(f, name_of_str(f.nm, "Type"), f.ix.env, PK_FIELD())
    f.pa.bounds.d[f.ty.a.d[p]] = ty
    return p
}

// Records of f.ix.se.needs: function, number of the parameter, trait, position
fn need_add(mut f: Front, p: int, trait_ty: int) {
    let env = f.ix.env
    if env <= 0 || f.ix.guard > 0 { return }
    let num = f.ty.a.d[p]
    let own = f.pa.own.d[num]
    if own != env && own != f.de.own.d[env] { return }
    mut i = f.ix.se.needs.n - 4
    while i >= 0 {
        if f.ix.se.needs.d[i] != env { i = 0 } else { if f.ix.se.needs.d[i + 1] == num && f.ix.se.needs.d[i + 2] == trait_ty { return } }
        i -= 4
    }
    ints_push(f.ix.se.needs, env)
    ints_push(f.ix.se.needs, num)
    ints_push(f.ix.se.needs, trait_ty)
    ints_push(f.ix.se.needs, f.ix.at)
}

// The body of f.ix.env calls the generic function g with the type arguments xt
fn need_call(mut f: Front, g: int, xt: int, at: int) {
    if xt == 0 || f.ix.env <= 0 || f.ix.guard > 0 { return }
    ints_push(f.ix.se.calls, f.ix.env)
    ints_push(f.ix.se.calls, g)
    ints_push(f.ix.se.calls, xt)
    ints_push(f.ix.se.calls, at)
}

fn needs_test(mut f: Front) {
    needs_open(f)
    needs_plain(f)
    while f.ix.se.idone < f.ix.se.inst.n {
        inst_test(f, f.ix.se.idone)
        f.ix.se.idone += 4
    }
}

// Loops over the fields of a known type in functions without parameters: no instance asks for them. After all bodies
fn needs_plain(mut f: Front) {
    for i in irange(0, f.ix.se.ndone / 4) {
        let r = 4 * i
        let num = f.ix.se.needs.d[r + 1]
        if f.pa.num.d[num] == PK_FIELD() { if fn_pars(f, f.ix.se.needs.d[r]) == 0 { need_fields(f, 0 - 1, r, f.ix.se.needs.d[r + 2], f.pa.bounds.d[num]) } }
    }
}

// Enters what new bodies need and call. A call whose types are all known begins an instance
fn needs_open(mut f: Front) {
    mut i = f.ix.se.ndone
    while i < f.ix.se.needs.n {
        tab_add(f.ix.tab, KT_NEED(f.ix.se.needs.d[i]), 0, i)
        i += 4
    }
    f.ix.se.ndone = i
    let first = f.ix.se.cdone
    i = first
    while i < f.ix.se.calls.n {
        tab_add(f.ix.tab, KT_CALLS(f.ix.se.calls.d[i]), 0, i)
        i += 4
    }
    f.ix.se.cdone = i
    i = first
    while i < f.ix.se.calls.n {
        inst_add(f, f.ix.se.calls.d[i + 1], f.ix.se.calls.d[i + 2], 0 - 1, f.ix.se.calls.d[i], f.ix.se.calls.d[i + 3])
        i += 4
    }
}

fn link_add(mut f: Front, up: int, env: int, h: int, i: int, at: int) {
    ints_push(f.ix.se.links, up)
    ints_push(f.ix.se.links, env)
    ints_push(f.ix.se.links, h)
    ints_push(f.ix.se.links, i)
    ints_push(f.ix.se.links, at)
}

// Records of f.ix.se.inst: function, type arguments, instance that calls it or -1, position of the call. env: the function that calls when up = -1
fn inst_add(mut f: Front, g: int, xt: int, up: int, env: int, at: int) {
    if f.ix.se.inst.n > 400000 || (list_flags(f.ty, xt) & 7) != 0 { return }
    mut h = g
    mut args = xt
    let own = f.de.own.d[g]
    if own != 0 {
        if f.de.kind.d[own] == D_TRAIT() {
            // The function of the impl for these types
            mut out = ints_new(2)
            h = trait_call(f, g, xt, out)
            if h <= 0 { return }
            args = out.d[0]
        }
    }
    if args == 0 || fn_pars(f, h) == 0 { link_add(f, up, env, h, 0 - 1, at) ; return }
    let old = tab_first(f.ix.tab, KT_INST(h), args)
    if old >= 0 { link_add(f, up, env, h, f.ix.tab.val.d[old], at) ; return }
    // A function that calls itself with larger types: the lowering reports it
    for i in irange(0, tl_len(f.ty, args)) { if args_depth(f, tl_at(f.ty, args, i)) > DEEPEST_ARGS() { return } }
    tab_add(f.ix.tab, KT_INST(h), args, f.ix.se.inst.n)
    link_add(f, up, env, h, f.ix.se.inst.n, at)
    ints_push(f.ix.se.inst, h)
    ints_push(f.ix.se.inst, args)
    ints_push(f.ix.se.inst, up)
    ints_push(f.ix.se.inst, at)
}

fn inst_test(mut f: Front, k: int) {
    let g = f.ix.se.inst.d[k]
    let args = f.ix.se.inst.d[k + 1]
    let pars = fn_pars(f, g)
    mut e = tab_first(f.ix.tab, KT_NEED(g), 0)
    while e >= 0 {
        let r = f.ix.tab.val.d[e]
        let num = f.ix.se.needs.d[r + 1]
        let trait_ty = ty_subst(f.ty, f.ix.se.needs.d[r + 2], pars, args)
        if f.pa.num.d[num] == PK_FIELD() { need_fields(f, k, r, trait_ty, ty_subst(f.ty, f.pa.bounds.d[num], pars, args)) } else {
            let t = ty_subst(f.ty, ty_make(f.ty, K_PAR(), num, f.pa.num.d[num]), pars, args)
            if !bound_ok(f, t, trait_ty) { need_fails(f, k, r, t, trait_ty, 0, 0) }
        }
        e = f.ix.tab.next.d[e]
    }
    e = tab_first(f.ix.tab, KT_CALLS(g), 0)
    while e >= 0 {
        let c = f.ix.tab.val.d[e]
        let xt = f.ix.se.calls.d[c + 2]
        let p = field_par_in(f, xt)
        let there = f.ix.se.calls.d[c + 3]
        if p == 0 { inst_add(f, f.ix.se.calls.d[c + 1], tl_subst(f.ty, xt, pars, args), k, 0, there) } else {
            // One instance for each field
            let base = f.ix.stk.n
            fields_push(f, ty_subst(f.ty, f.pa.bounds.d[f.ty.a.d[p]], pars, args))
            for i in irange(base, f.ix.stk.n) {
                inst_add(f, f.ix.se.calls.d[c + 1], tl_subst(f.ty, tl_subst(f.ty, xt, tl_one(f.ty, p), tl_one(f.ty, f.ix.stk.d[i])), pars, args), k, 0, there)
            }
            f.ix.stk.n = base
        }
        e = f.ix.tab.next.d[e]
    }
}

// The type of a field among the types of a list, 0 = none
fn field_par_in(f: Front, list: int) -> int {
    for i in irange(0, tl_len(f.ty, list)) {
        let t = tl_at(f.ty, list, i)
        if f.ty.kind.d[t] == K_PAR() && f.ty.b.d[t] == PK_FIELD() { return t }
    }
    return 0
}

// Appends the types of all fields of a structure, tuple or enum to f.ix.stk
fn fields_push(mut f: Front, t: int) {
    let k = f.ty.kind.d[t]
    if k == K_TUPLE() { for i in irange(0, tl_len(f.ty, f.ty.a.d[t])) { ints_push(f.ix.stk, tl_at(f.ty, f.ty.a.d[t], i)) } }
    if k != K_NOM() { return }
    let d = f.ty.a.d[t]
    if f.de.state.d[d] == 0 { sig(f, d) }
    let count = info(f, d, I_NFIELDS())
    if f.de.kind.d[d] == D_STRUCT() { fields_some(f, info(f, d, I_FIELDS()), count, t) ; return }
    for v in irange(0, count) {
        let r = variant_rec(f, d, v)
        fields_some(f, f.de.pool.d[r + VI_FIELDS()], f.de.pool.d[r + VI_NFIELDS()], t)
    }
}

fn fields_some(mut f: Front, at: int, count: int, t: int) {
    let pars = info(f, f.ty.a.d[t], I_GENS())
    for i in irange(0, count) { ints_push(f.ix.stk, ty_subst(f.ty, f.de.pool.d[at + i * FI_SIZE() + FI_TYPE()], pars, f.ty.b.d[t])) }
}

fn need_fields(mut f: Front, k: int, r: int, trait_ty: int, t: int) {
    let base = f.ix.stk.n
    fields_push(f, t)
    for i in irange(base, f.ix.stk.n) {
        let ft = f.ix.stk.d[i]
        let p = ty_make(f.ty, K_PAR(), f.ix.se.needs.d[r + 1], PK_FIELD())
        let tt = ty_subst(f.ty, trait_ty, tl_one(f.ty, p), tl_one(f.ty, ft))
        if !bound_ok(f, ft, tt) { f.ix.stk.n = base ; need_fails(f, k, r, ft, tt, t, i - base) ; return }
    }
    f.ix.stk.n = base
}

// Does a value of type t hold a Secret of the library? Looks at no more than 300 parts: only messages ask
fn holds_secret(mut f: Front, t: int) -> bool {
    let base = f.ix.stk.n
    ints_push(f.ix.stk, t)
    mut i = base
    mut found = false
    while i < f.ix.stk.n && i < base + 300 && !found {
        let u = f.ix.stk.d[i]
        let k = f.ty.kind.d[u]
        if k == K_ARR() || k == K_RUN() || k == K_MRUN() { ints_push(f.ix.stk, f.ty.a.d[u]) }
        if k == K_NOM() {
            let d = f.ty.a.d[u]
            found = pkg_of(f, d) == 1 && name_is(f.nm, f.de.name.d[d], "Secret")
            for j in irange(0, tl_len(f.ty, f.ty.b.d[u])) { ints_push(f.ix.stk, tl_at(f.ty, f.ty.b.d[u], j)) }
        }
        if !found && (k == K_NOM() || k == K_TUPLE()) { fields_push(f, u) }
        i += 1
    }
    f.ix.stk.n = base
    return found
}

// `Login` holds a Secret, which is never written. False: another reason
fn say_secret(mut f: Front, x: int, t: int, trait_ty: int, at: int) -> bool {
    let item = lang_no(f, f.ty.a.d[trait_ty])
    if item != LANG_SHOW() && item != LANG_COPY() { return false }
    if !holds_secret(f, t) { return false }
    let own = f.ty.kind.d[t] == K_NOM() && name_is(f.nm, f.de.name.d[f.ty.a.d[t]], "Secret")
    if own { say(f, " is never ") } else { say(f, " holds a `Secret`, which is never ") }
    if item == LANG_COPY() { say(f, "copied or ") }
    say(f, "written")
    why(f, x, at)
    say(f, "write or give the other parts one by one")
    return true
}

// What a trait of the language allows, in words: File cannot be ...
fn say_cannot(mut f: Front, trait_ty: int) {
    let item = lang_no(f, f.ty.a.d[trait_ty])
    if item == LANG_EQ() { say(f, " cannot be compared with `==`") ; return }
    if item == LANG_ORD() { say(f, " has no order") ; return }
    if item == LANG_HASH() { say(f, " cannot be hashed") ; return }
    if item == LANG_SHOW() { say(f, " cannot be shown as text") ; return }
    if item == LANG_COPY() { say(f, " cannot be copied") ; return }
    if item == LANG_NAMED() { say(f, " is no function that is given by its name and takes only values") ; return }
    say(f, " has no ")
    tell_ty(f, trait_ty)
}

// Part i of the parts that fields_push finds in t: `Config.socket`, `Event.Key.code`
fn say_field(mut f: Front, t: int, i: int) {
    put(f.dg.text, 96)
    put_type(f.dg.text, f, t)
    mut rec = 0
    mut n = i
    if f.ty.kind.d[t] == K_NOM() {
        let d = f.ty.a.d[t]
        if f.de.kind.d[d] == D_STRUCT() { rec = field_rec(f, d, i) } else {
            for v in irange(0, info(f, d, I_NFIELDS())) {
                let r = variant_rec(f, d, v)
                let count = f.de.pool.d[r + VI_NFIELDS()]
                if n >= 0 && n < count {
                    put(f.dg.text, 46)
                    put_name(f.dg.text, f.nm, f.de.pool.d[r + VI_NAME()])
                    rec = f.de.pool.d[r + VI_FIELDS()] + n * FI_SIZE()
                    break
                }
                n -= count
            }
        }
    }
    put(f.dg.text, 46)
    mut name = 0
    if rec != 0 { name = f.de.pool.d[rec + FI_NAME()] }
    if name != 0 { put_name(f.dg.text, f.nm, name) } else { put_int(f.dg.text, n) }
    put(f.dg.text, 96)
}

// Instance k has type t for a parameter, or for a field of type `whole`, but the body needs more of it: record r of needs. The message
// stands at the call in code without parameters
fn need_fails(mut f: Front, k: int, r: int, t: int, trait_ty: int, whole: int, field: int) {
    mut top = k
    if k >= 0 { while f.ix.se.inst.d[top + 2] >= 0 { top = f.ix.se.inst.d[top + 2] } }
    let at = if k >= 0 { f.ix.se.inst.d[top + 3] } else { f.ix.se.needs.d[r + 3] }
    if tab_first(f.ix.tab, KT_TOLD(), at) >= 0 { return }
    tab_add(f.ix.tab, KT_TOLD(), at, 1)
    let x = err(f, 311, at, at + 1)
    if whole != 0 { say_field(f, whole, field) ; say(f, ": ") }
    tell_ty(f, t)
    if say_secret(f, x, t, trait_ty, at) { return }
    say_cannot(f, trait_ty)
    say(f, ", which ")
    tell_fn(f, if k >= 0 { f.ix.se.inst.d[k] } else { f.ix.se.needs.d[r] })
    say(f, " needs")
    if whole != 0 { say(f, " of every field") }
    if k >= 0 {
        why(f, x, f.ix.se.needs.d[r + 3])
        say(f, "it is needed here")
    }
    mut i = k
    mut steps = 0
    while i != top && steps < 6 {
        why(f, x, f.ix.se.inst.d[i + 3])
        say(f, "called here")
        i = f.ix.se.inst.d[i + 2]
        steps += 1
    }
    let lack = lacking(f, trait_ty, t, 0)
    if lack != 0 && lack != t {
        why(f, x, at)
        say(f, "because of its part ")
        tell_ty(f, lack)
    }
}

fn tell_fn(mut f: Front, g: int) { say_tick(f) ; say_fn_path(f, g) ; say_tick(f) }

// List.push, sort
fn say_fn_path(mut f: Front, g: int) {
    let own = f.de.own.d[g]
    if own != 0 {
        if f.de.name.d[own] != 0 { say_name(f, f.de.name.d[own]) ; say(f, ".") } else {
            let t = info(f, own, I_SELF())
            if t != 0 && f.ty.kind.d[t] == K_NOM() { say_name(f, f.de.name.d[f.ty.a.d[t]]) ; say(f, ".") }
        }
    }
    say_name(f, f.de.name.d[g])
}

// The innermost part of t that lacks the trait
fn lacking(mut f: Front, trait_ty: int, t: int, depth: int) -> int {
    if depth > 20 { return t }
    let k = f.ty.kind.d[t]
    let base = f.ix.stk.n
    if k == K_ARR() || k == K_RUN() || k == K_MRUN() { ints_push(f.ix.stk, f.ty.a.d[t]) } else { fields_push(f, t) }
    if k == K_NOM() { for i in irange(0, tl_len(f.ty, f.ty.b.d[t])) { ints_push(f.ix.stk, tl_at(f.ty, f.ty.b.d[t], i)) } }
    mut part = 0
    for j in irange(base, f.ix.stk.n) { if part == 0 { if !bound_ok(f, f.ix.stk.d[j], trait_ty) { part = f.ix.stk.d[j] } } }
    f.ix.stk.n = base
    if part == 0 || part == t { return t }
    return lacking(f, trait_ty, part, depth + 1)
}
