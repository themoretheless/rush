// Messages of the checker, second part: variables, members, places, patterns, branches, loops.

// ---- variables --------------------------------------------------------------------------------------------------------
// The statement that made variable v: N_LET, N_FOR, N_MATCH, N_LETCOND, 0 = something else
fn made_by(c: Check, v: int) -> int {
    if v < c.lo0 { return 0 }
    return c.us.value.d[v - c.lo0]
}

// The value variable v was taken from, 0 = unknown
fn made_from(f: Front, c: Check, v: int) -> int {
    let s = made_by(c, v)
    if s == 0 { return 0 }
    let k = f.ast.k.d[s]
    if k == N_LET() { return f.ast.c.d[s] }
    if k == N_FOR() || k == N_LETCOND() { return f.ast.b.d[s] }
    if k == N_MATCH() { return f.ast.a.d[s] }
    return 0
}

// Is v the whole pattern of a `let`?
fn made_alone(f: Front, c: Check, v: int) -> bool {
    let s = made_by(c, v)
    if s == 0 { return false }
    return f.ast.k.d[s] == N_LET() && f.ast.a.d[s] == f.lo.node.d[v]
}

// Does the statement begin with the word `let`?
fn has_let(f: Front, at: int) -> bool { return f.src.text.d[at] == 108 && f.src.text.d[at + 1] == 101 && f.src.text.d[at + 2] == 116 && f.src.text.d[at + 3] <= 32 }

// The repair that makes variable v changeable: `let` becomes `mut`, inside of patterns `mut` stands before the name
fn fix_mut(mut f: Front, mut c: Check, d: int, v: int, safe: int) {
    let p = f.lo.node.d[v]
    if made_alone(f, c, v) {
        let at = f.ast.at.d[made_by(c, v)]
        if has_let(f, at) { fix(f, d, at, at + 3, safe) ; say(f, "mut") ; return }
    }
    fix_before(f, d, p, safe)
    say(f, "mut ")
}

fn msg_unread(mut f: Front, mut c: Check, v: int, x: int) {
    let name = f.lo.name.d[v]
    if name <= 0 { return }
    // Synthetic bindings such as $select have no editable source name.
    if name_first(f, name) == 36 { return }
    let p = f.lo.node.d[v]
    let ch = c.us.chnode.d[x]
    let s = c.us.copyof.d[x]
    if c.us.change.d[x] > 0 && s != 0 && ch != 0 {
        // Rule C: whoever changes a copy of an element and does not look at it wanted to change the element
        mut whole = false
        if f.ast.k.d[ch] == N_ASSIGN() { whole = f.ast.b.d[ch] == 0 && f.ast.k.d[f.ast.a.d[ch]] == N_NAME() }
        if !whole { msg_lost(f, c, v, s, ch) ; return }
    }
    if c.us.change.d[x] > 0 {
        mut at = ch
        if ch == 0 { at = p }
        let d = err_at(f, 1401, at)
        say(f, "the value that ")
        tell_name(f, name)
        say(f, " gets here is never read")
        why_node(f, d, p)
        say(f, "declared here")
        return
    }
    // A loop that only counts is no mistake
    if f.ast.k.d[made_by(c, v)] == N_FOR() && made_by(c, v) != 0 { return }
    let e = err_at(f, 1401, p)
    tell_name(f, name)
    say(f, " is never read")
    fix_node(f, e, p, 0)
    say(f, "_")
    if f.nm.size.d[name] > 1 { say_name(f, name) }
}

// s = the `let` or `for` that makes the copy v, ch = its last change
fn msg_lost(mut f: Front, mut c: Check, v: int, s: int, ch: int) {
    let of = made_from(f, c, v)
    let d = err_at(f, 403, ch)
    say(f, "this changes ")
    tell_name(f, f.lo.name.d[v])
    say(f, ", a copy of ")
    let pattern = f.ast.k.d[s] == N_MATCH() || f.ast.k.d[s] == N_LETCOND()
    if f.ast.k.d[s] == N_FOR() { say(f, "an element of ") } else if pattern { say(f, "a part of ") }
    tell_node(f, of)
    say(f, ", and nobody reads the copy afterwards")
    why_node(f, d, f.lo.node.d[v])
    say(f, "the copy is made here; `mut` in front of the place gives a second name to it instead")
    if pattern { return }
    if f.ast.k.d[s] == N_FOR() {
        // for mut p in ps  ->  for p in mut ps
        fix(f, d, f.ast.at.d[f.ast.a.d[s]], f.ast.to.d[of], 0)
        let p = f.ast.a.d[s]
        if f.ast.k.d[p] == P_BIND() { say_name(f, f.lo.name.d[v]) } else { say_node(f, p) }
        say(f, " in mut ")
        say_node(f, of)
        return
    }
    fix(f, d, f.ast.at.d[s], f.ast.to.d[of], 0)
    say(f, "let ")
    say_name(f, f.lo.name.d[v])
    say(f, " = mut ")
    say_node(f, of)
}

// Type variable u is still unknown at the end of the body
fn msg_unknown(mut f: Front, mut c: Check, u: int) {
    if f.dg.code.n >= 900 { return }
    for v in irange(c.lo0, f.lo.ty.n) {
        if f.lo.name.d[v] != 0 && f.lo.kind.d[v] != LK_ERROR() && ty_holds(f, f.lo.ty.d[v], u, 0) { msg_unknown_local(f, c, v) ; return }
    }
    let at = f.ty.vat.d[u]
    if at < 0 {
        // Another message has asked already; its repair alone does not help
        if at < 0 - 1 { f.dg.xtextn.d[f.dg.xfirst.d[0 - 2 - at]] = 0 ; f.dg.xto.d[f.dg.xfirst.d[0 - 2 - at]] = f.dg.xat.d[f.dg.xfirst.d[0 - 2 - at]] }
        return
    }
    if at == 0 {
        // Made while a function was looked for: the place is that of a node with this type
        for i in irange(0, min2(c.late.n, 2000)) {
            let n = c.late.d[i]
            if ty_holds(f, f.ast.ty.d[n], u, 0) {
                let e = err_at(f, 320, n)
                f.dg.got.d[e] = ty_full(f.ty, f.ast.ty.d[n])
                say(f, "nothing says which type this has")
                why_node(f, e, n)
                say(f, "a part of its type depends on something that is not written")
                return
            }
        }
        return
    }
    mut to = at
    let end = f.src.text.n
    while to < end && f.src.text.d[to] > 32 && f.src.text.d[to] != 40 && f.src.text.d[to] != 44 && f.src.text.d[to] != 41 && f.src.text.d[to] != 59 { to += 1 }
    let d = err(f, 320, at, max2(to, at + 1))
    say(f, "nothing says which type this has")
    why(f, d, at)
    say(f, "write it where the value is made: `List<int>()`, `let x: int? = None`, `f<int>(…)`")
}

fn msg_unknown_local(mut f: Front, mut c: Check, v: int) {
    let p = f.lo.node.d[v]
    let t = ty_full(f.ty, f.lo.ty.d[v])
    let d = err_at(f, 320, p)
    f.dg.got.d[d] = t
    say(f, "nothing says ")
    if elem_of(f, t) != 0 { say(f, "what is in ") } else { say(f, "which type ") }
    tell_name(f, f.lo.name.d[v])
    if elem_of(f, t) == 0 { say(f, " has") }
    if f.ty.kind.d[t] != K_VAR() { say(f, ": it is ") ; tell_a(f, t) }
    if f.ast.k.d[p] == P_BIND() {
        // Only the whole pattern of a `let` can have a type behind it
        let s = made_by(c, v)
        mut whole = p
        if s != 0 { if f.ast.k.d[s] == N_LET() { whole = f.ast.a.d[s] } }
        if s == 0 || f.ast.k.d[s] == N_LET() {
            fix_behind(f, d, whole, 0)
            say(f, ": ")
            if whole == p { say_filled(f, t) } else { say_filled(f, ty_full(f.ty, f.ast.ty.d[whole])) }
        } else {
            let from = made_from(f, c, v)
            if from != 0 { why_node(f, d, from) ; say(f, "the type is missing where this value is made") }
        }
    }
    vars_error(f, t)
}

// A type as text with `int` where something is unknown
fn say_filled(mut f: Front, t: int) {
    mut b = bytes_new(64)
    put_type(b, f, t)
    for i in irange(0, b.n) {
        let x = b.d[i]
        mut alone = x == 95
        if alone && i > 0 { alone = !is_letter(b.d[i - 1]) }
        if alone && i + 1 < b.n { alone = !is_letter(b.d[i + 1]) }
        if alone { say(f, "int") } else { put(f.dg.text, x) }
    }
}

fn is_letter(x: int) -> bool { return (x >= 97 && x <= 122) || (x >= 65 && x <= 90) || (x >= 48 && x <= 57) || x == 95 }

// Does type ty contain the variable u?
fn ty_holds(f: Front, ty: int, u: int, depth: int) -> bool {
    let t = ty_head(f.ty, ty)
    if (f.ty.flags.d[t] & TF_VAR()) == 0 || depth > 12 { return false }
    let k = f.ty.kind.d[t]
    if k == K_VAR() { return f.ty.a.d[t] == u }
    mut list = 0
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() { list = f.ty.b.d[t] }
    if k == K_TUPLE() || k == K_DIMS() || k == K_FN() || k == K_DFN() { list = f.ty.a.d[t] }
    if list != 0 { for i in irange(0, tl_len(f.ty, list)) { if ty_holds(f, tl_at(f.ty, list, i), u, depth + 1) { return true } } }
    if k == K_FN() || k == K_DFN() { return ty_holds(f, f.ty.b.d[t], u, depth + 1) }
    if list != 0 { return false }
    return ty_holds(f, f.ty.a.d[t], u, depth + 1)
}

// state: 1 = has no value on any way, 3 = has none on some
fn msg_no_value(mut f: Front, mut c: Check, n: int, v: int, state: int) {
    let d = err_at(f, 408, n)
    tell_name(f, f.lo.name.d[v])
    if (state & 2) == 0 { say(f, " has no value yet") } else { say(f, " has no value on some of the ways that lead here") }
    let p = f.lo.node.d[v]
    why_node(f, d, p)
    say(f, "declared here without one")
    let s = made_by(c, v)
    if s != 0 {
        fix_behind(f, d, s, 0)
        say(f, " = ?value")
    }
}

fn msg_twice(mut f: Front, mut c: Check, v: int, n: int, inloop: int) {
    let d = err_at(f, 409, n)
    if inloop == 1 { say(f, "every round of the loop gives ") } else { say(f, "a `let` gets its value once, and ") }
    tell_name(f, f.lo.name.d[v])
    if inloop == 1 { say(f, " a value, and a `let` gets one only once") } else { say(f, " may have one already") }
    let i = una_find(c, v)
    if i >= 0 && inloop == 0 {
        let first = c.fl.una.d[i + 2]
        if first != 0 { why_node(f, d, first) ; say(f, "the first value") }
    }
    why_node(f, d, f.lo.node.d[v])
    say(f, "declared here")
    fix_mut(f, c, d, v, 1)
}

fn msg_not_mut(mut f: Front, mut c: Check, n: int, v: int, mode: int, whole: bool) {
    let k = f.lo.kind.d[v]
    let name = f.lo.name.d[v]
    if k == LK_PARAM() { msg_param_fixed(f, c, n, v, whole) ; return }
    let d = err_at(f, 404, n)
    tell_name(f, name)
    if k != LK_VAR() {
        say(f, " cannot be changed")
        why_node(f, d, f.lo.node.d[v])
        if k == LK_INDEX() || k == LK_QUANT() { say(f, "it runs through its range by itself") } else { say(f, "declared here") }
        fix_node(f, d, n, 0)
        say(f, "?variable")
        return
    }
    if mode == PL_ARG() || mode == PL_SELF() { say(f, " is changed by this call, but it was declared with `let`") } else { say(f, " never changes: it was declared with `let`") }
    let p = f.lo.node.d[v]
    let s = made_by(c, v)
    why_node(f, d, p)
    say(f, "declared here")
    if s != 0 {
        let sk = f.ast.k.d[s]
        let from = made_from(f, c, v)
        if sk == N_FOR() && f.ast.k.d[from] != N_RANGE() && !whole && place_like(f, from) {
            // for p in ps { p.x = 1 }: never applied by itself, somebody may have meant a copy (8.1)
            // Emit both edits in source order for an immutable collection.
            let owner = root_local(f, from)
            mut binding = 0 - 1
            if owner != 0 && f.lo.mu.d[owner] == 0 {
                let decl = made_by(c, owner)
                if decl != 0 && f.ast.k.d[decl] == N_LET() {
                    let at = f.ast.at.d[decl]
                    if at < f.ast.at.d[from] && has_let(f, at) { binding = at }
                }
            }
            mut x = 0
            if binding >= 0 {
                x = fix(f, d, binding, binding + 3, 0)
                say(f, "mut")
                fix_also(f, f.ast.at.d[from], f.ast.at.d[from])
            } else { x = fix_before(f, d, from, 0) }
            say(f, "mut ")
            fix_title(f, x)
            say(f, "the elements themselves change")
            return
        }
        if sk == N_LET() && !whole && from != 0 { if is_part(f, from) && made_alone(f, c, v) {
            if has_let(f, f.ast.at.d[s]) {
                let y = fix(f, d, f.ast.at.d[s], f.ast.at.d[s] + 3, 0)
                say(f, "mut")
                fix_title(f, y)
                say(f, "change a copy")
            }
            let z = fix_before(f, d, from, 0)
            say(f, "mut ")
            fix_title(f, z)
            say(f, "change ")
            tell_node(f, from)
            say(f, " itself")
            return
        } }
        if (sk == N_MATCH() || sk == N_LETCOND()) && !whole {
            let q = fix_before(f, d, from, 0)
            say(f, "mut ")
            fix_title(f, q)
            say(f, "the names of the pattern are second names of the parts")
        }
    }
    // `i += 1` in a `for` skips rounds in other languages, here it changes the name of this round only
    fix_mut(f, c, d, v, b2i(s == 0 || f.ast.k.d[s] == N_LET()))
}

fn msg_param_fixed(mut f: Front, mut c: Check, n: int, v: int, whole: bool) {
    let p = f.lo.node.d[v]
    if f.lo.name.d[v] == NM_SELF() {
        let d = err_at(f, 410, n)
        say(f, "this method changes `self`, which it may only read")
        why_node(f, d, p)
        say(f, "`mut self` allows it")
        mut sure = 0
        if c.d > 0 { if f.de.own.d[c.d] != 0 { sure = b2i(f.de.kind.d[f.de.own.d[c.d]] != D_IMPL() || info(f, f.de.own.d[c.d], I_TRAIT()) == 0) } }
        fix_before(f, d, p, sure)
        say(f, "mut ")
        return
    }
    let e = err_at(f, 404, n)
    say(f, "the parameter ")
    tell_name(f, f.lo.name.d[v])
    say(f, " can only be read")
    why_node(f, e, p)
    say(f, "declared here")
    if f.ast.k.d[p] != D_PARAM() {
        // A closure: |v| v += 1
        fix_before(f, e, p, 0)
        say(f, "mut ")
        return
    }
    let x = fix_before(f, e, p, 0)
    say(f, "mut ")
    fix_title(f, x)
    say(f, "the variable of the caller changes; the call then says `mut` as well")
    let body = dec(f.ast, f.de.node.d[c.d], R_BODY())
    if body == 0 { return }
    let at = f.ast.at.d[body] + 1
    let y = fix(f, e, at, at, 0)
    say(f, " mut ")
    say_name(f, f.lo.name.d[v])
    say(f, " = ")
    say_name(f, f.lo.name.d[v])
    put(f.dg.text, 10)
    fix_title(f, y)
    say(f, "a copy inside of this function changes")
}

// The code of a task would change variable v from outside
fn msg_wall(mut f: Front, mut c: Check, n: int, v: int) {
    let d = err_at(f, 413, n)
    tell_name(f, f.lo.name.d[v])
    say(f, " belongs to the code around this task: a task works with the values as they were when it began, and gives its result back")
    why_node(f, d, f.lo.node.d[v])
    say(f, "declared here")
    fix_node(f, d, n, 0)
    say(f, "?own_variable")
    f.lo.mu.d[v] = 1
}

// Closure x with value n is kept as a `dyn fn` and changes the outer variable v in node ch
fn msg_stored_change(mut f: Front, mut c: Check, n: int, x: int, v: int, ch: int) {
    let d = err_at(f, 413, ch)
    say(f, "this closure is kept as a `dyn fn`, which owns a copy of ")
    tell_name(f, f.lo.name.d[v])
    say(f, ": the change would be lost")
    why_node(f, d, f.lo.node.d[v])
    say(f, "declared here")
    if x != n { why_node(f, d, n) ; say(f, "it becomes a `dyn fn` here") }
    let s = f.lo.node.d[v]
    if f.ast.k.d[s] == P_BIND() {
        why_node(f, d, x)
        say(f, "a parameter of type `fn` takes closures that change variables; a stored one gives its result back, or shares an `Atomic` or a `Mutex`")
    }
    fix_node(f, d, ch, 0)
    say(f, "?result")
}

// ---- things that are no values ------------------------------------------------------------------------------------------
fn msg_module_value(mut f: Front, mut c: Check, n: int) {
    let d = err_at(f, 203, n)
    tell_node(f, n)
    say(f, " is a module; a dot and a name behind it choose something from it")
    fix_behind(f, d, n, 0)
    say(f, ".?name")
}

fn msg_variant_fields(mut f: Front, mut c: Check, n: int, decl: int, i: int) {
    let d = err_at(f, 314, n)
    let r = variant_rec(f, decl, i)
    tell_name(f, f.de.pool.d[r + VI_NAME()])
    say(f, " needs its ")
    let nf = f.de.pool.d[r + VI_NFIELDS()]
    if nf == 1 { say(f, "part") } else { say_count(f, nf, "part") }
    why_node(f, d, f.de.pool.d[r + VI_NODE()])
    say(f, "declared here")
    fix_behind(f, d, n, 0)
    say(f, "(")
    let first = f.de.pool.d[r + VI_FIELDS()]
    for j in irange(0, nf) {
        if j > 0 { say(f, ", ") }
        let name = f.de.pool.d[first + j * FI_SIZE() + FI_NAME()]
        say(f, "?")
        if name != 0 { say_name(f, name) } else { say(f, "value") }
    }
    say(f, ")")
}

// Members of a module as relatives of `name`
fn near_module(mut f: Front, node: int, name: int, from: int) {
    let m = f.ix.nmod.d[node]
    for d in irange(1, f.de.kind.n) {
        if f.de.own.d[d] == 0 && f.de.mod.d[d] == m && f.de.name.d[d] != 0 { if pkg_of(f, d) == from || is_pub(f, d) { near_try(f, name, f.de.name.d[d], d, 0) } }
    }
    for q in irange(2, f.ix.nname.n) { if f.ix.nup.d[q] == node { near_try(f, name, f.ix.nname.d[q], 0, 1) } }
}

// module.name: the module has nothing of this name
fn msg_no_member_mod(mut f: Front, mut c: Check, n: int, node: int, name: int) -> int {
    // math.inf, np.nan
    if name_is(f.nm, name, "inf") || name_is(f.nm, name, "INFINITY") { foreign_instead(f, n, name, "f64.INFINITY") ; return typed(f, c, n, TY_F64()) }
    if name_is(f.nm, name, "nan") || name_is(f.nm, name, "NAN") { foreign_instead(f, n, name, "f64.NAN") ; return typed(f, c, n, TY_F64()) }
    let at = name_at(f, n)
    let to = f.ast.to.d[n]
    f.ix.near.n = 0
    // The same name in one other module
    mut other = 0
    mut count = 0
    let from = f.ix.mpkg.d[c.module]
    for d in irange(1, f.de.kind.n) {
        if f.de.name.d[d] == name && f.de.own.d[d] == 0 && f.de.kind.d[d] != D_TEST() { if pkg_of(f, d) == from || is_pub(f, d) { other = d ; count += 1 } }
    }
    if count == 0 && f.ix.nears < 60 { f.ix.nears += 1 ; near_module(f, node, name, from) }
    let x = err(f, 201, at, to)
    say(f, "the module ")
    tell_name(f, f.ix.nname.d[node])
    say(f, " has no ")
    tell_name(f, name)
    if count == 1 {
        why(f, x, decl_at(f, other))
        say_decl(f, other)
        fix_node(f, x, n, b2i(!opens_door(f, other)))
        if has_flag(f, other, DF_PRELUDE()) || f.de.mod.d[other] == c.module { say_name(f, name) } else { say_path(f, other) }
        return typed(f, c, n, TY_ERR())
    }
    near_say(f, x, at, to)
    return typed(f, c, n, TY_ERR())
}

// Has declaration d an outer effect? A repair never brings one in by itself
fn opens_door(f: Front, d: int) -> bool {
    if f.de.kind.d[d] != D_FN() { return false }
    if (info(f, d, I_EFFECTS()) & door_bits()) != 0 { return true }
    let list = dec(f.ast, f.de.node.d[d], R_CLAUSES())
    for i in irange(0, list_len(f.ast, list)) {
        let cl = list_at(f.ast, list, i)
        if f.ast.a.d[cl] == CL_USES() && f.ast.c.d[cl] != 0 { return true }
    }
    return false
}
fn door_bits() -> int { return EF_FS_READ() + EF_FS_WRITE() + EF_NET() + EF_PROC() + EF_ENV() + EF_LISTEN() + EF_MCP() + EF_EDIT() + EF_DEPS() }

fn msg_dot_name(mut f: Front, mut c: Check, n: int, name: int) {
    let d = err_at(f, 201, n)
    say(f, "nothing tells which type `.")
    say_name(f, name)
    say(f, "` belongs to")
    why_node(f, d, n)
    say(f, "a name behind a dot alone is a choice of an enum, and none is wanted here")
    // An enum that has it
    mut found = 0
    mut count = 0
    for e in irange(1, f.de.kind.n) {
        if f.de.kind.d[e] == D_ENUM() { if pkg_of(f, e) == f.ix.mpkg.d[c.module] { if variant_like(f, e, name) >= 0 { found = e ; count += 1 } } }
    }
    fix_node(f, d, n, b2i(count == 1))
    if count == 0 { f.dg.xtextn.d[f.dg.xfirst.d[d]] = 0 ; return }
    say_name(f, f.de.name.d[found])
    say(f, ".")
    let like = variant_like(f, found, name)
    say_name(f, f.de.pool.d[variant_rec(f, found, like) + VI_NAME()])
}

// Several traits have a function of this name; the candidates are in c.us.got
fn msg_ambiguous(mut f: Front, mut c: Check, n: int, t: int, name: int) -> int {
    let d = err_at(f, 203, n)
    tell_name(f, name)
    say(f, " of ")
    tell_ty(f, t)
    say(f, " can mean several functions")
    mut i = 0
    while i < c.us.got.n && i < 12 {
        let g = c.us.got.d[i]
        why(f, d, decl_at(f, g))
        say_decl(f, g)
        let own = f.de.own.d[g]
        if own != 0 {
            mut td = own
            if f.de.kind.d[own] == D_IMPL() { td = 0 ; if info(f, own, I_TRAIT()) != 0 { td = f.ty.a.d[info(f, own, I_TRAIT())] } }
            if td != 0 {
                mut obj = 0
                if f.ast.k.d[n] == N_FIELD() && has_self(f, g) { if f.ast.a.d[n] != 0 && rk(f.ast.rf.d[f.ast.a.d[n]]) != RK_TYPE() { obj = f.ast.a.d[n] } }
                // a.name(1) becomes Left.name(a, 1): the bracket behind the name is written again
                let to = f.ast.to.d[n]
                let call = obj != 0 && f.src.text.d[to] == 40
                fix(f, d, f.ast.at.d[n], to + b2i(call), 0)
                say_name(f, f.de.name.d[td])
                say(f, ".")
                say_name(f, name)
                if obj != 0 {
                    say(f, "(")
                    say_node(f, obj)
                    if !call { say(f, ")") } else { if f.src.text.d[to + 1] != 41 { say(f, ", ") } }
                }
            }
        }
        i += 3
    }
    return typed(f, c, n, TY_ERR())
}

fn msg_no_static(mut f: Front, mut c: Check, n: int, t: int, name: int) -> int {
    if f.ty.kind.d[t] == K_NOM() {
        let e = f.ty.a.d[t]
        if f.de.kind.d[e] == D_ENUM() {
            let i = variant_like(f, e, name)
            if i >= 0 {
                let d = err(f, 205, name_at(f, n), f.ast.to.d[n])
                say(f, "a choice of ")
                tell_name(f, f.de.name.d[e])
                say(f, " is written with its name")
                fix(f, d, name_at(f, n), f.ast.to.d[n], 1)
                say_name(f, f.de.pool.d[variant_rec(f, e, i) + VI_NAME()])
                f.ast.rf.d[n] = ref_make(RK_VARIANT(), i)
                return typed(f, c, n, t)
            }
            for v in irange(0, info(f, e, I_NFIELDS())) { near_try(f, name, f.de.pool.d[variant_rec(f, e, v) + VI_NAME()], 0, 0) }
        }
    }
    member_unknown(f, t, name, name_at(f, n), f.ast.to.d[n], 2)
    vars_error(f, t)
    return typed(f, c, n, TY_ERR())
}

// The value x has a type nobody knows yet, and its member is wanted
fn msg_unknown_member(mut f: Front, mut c: Check, n: int, x: int, name: int) -> int {
    let r = f.ast.rf.d[x]
    if rk(r) == RK_LOCAL() {
        let v = rnum(r)
        let p = f.lo.node.d[v]
        let d = err_at(f, 320, x)
        say(f, "nothing has said by now which type ")
        tell_name(f, f.lo.name.d[v])
        say(f, " has")
        why_node(f, d, p)
        say(f, "the type belongs here, because the first use needs it")
        if f.ast.k.d[p] == P_BIND() {
            fix_behind(f, d, p, 0)
            say(f, ": ")
            say_filled(f, ty_full(f.ty, f.lo.ty.d[v]))
        }
    } else {
        let e = err_at(f, 320, x)
        say(f, "nothing has said by now which type this value has")
        why_node(f, e, x)
        say(f, "put it into a variable with a type: `let x: int = …`")
    }
    vars_error(f, f.ast.ty.d[x])
    return typed(f, c, n, TY_ERR())
}

// x.name where the type t has no such field
fn msg_no_field(mut f: Front, mut c: Check, n: int, x: int, t: int, name: int) -> int {
    let at = name_at(f, n)
    let to = f.ast.to.d[n]
    let k = f.ty.kind.d[t]
    if k == K_NOM() {
        let decl = f.ty.a.d[t]
        if f.de.kind.d[decl] == D_STRUCT() {
            let i = field_find(f, decl, name)
            if i >= 0 { msg_hidden(f, c, n, decl, field_rec(f, decl, i)) ; return typed(f, c, n, ty_head(f.ty, field_type(f, t, decl, field_rec(f, decl, i)))) }
            if part_renamed(f, info(f, decl, I_FIELDS()), info(f, decl, I_NFIELDS()), name, at) >= 0 { return typed(f, c, n, TY_ERR()) }
        }
        if is_opt(f, t) || is_res(f, t) {
            // The value inside may have it
            let inner = nom_arg(f, t, 0)
            if member_in(f, c, inner, name, n) {
                let d = err(f, 206, at, to)
                tell_ty(f, t)
                say(f, " has no field ")
                tell_name(f, name)
                say(f, ", the value inside has one")
                fix_unwrap(f, c, d, x, t, inner)
                return typed(f, c, n, TY_ERR())
            }
        }
    }
    // .length, .count, .size: the names of other languages for a method
    let real = alias_find(f, t, name)
    if real != 0 {
        f.ix.at = f.ast.at.d[n]
        if method_find(f, t, real, c.us.got) >= 1 {
            let g = c.us.got.d[0]
            let xt = c.us.got.d[1]
            if f.de.kind.d[g] == D_FN() && has_self(f, g) {
                f.ast.b.d[n] = real
                let e = err(f, 205, at, to)
                tell_name(f, name)
                say(f, " is called `")
                say_name(f, real)
                say(f, "()` here")
                why(f, e, decl_at(f, g))
                say_decl(f, g)
                fix(f, e, at, to, b2i(info(f, g, I_NPAR()) == 1))
                say_name(f, real)
                say(f, "(")
                say_params(f, g, 1)
                say(f, ")")
                f.ast.b.d[n] = name
                return typed(f, c, n, ty_head(f.ty, ty_subst(f.ty, info(f, g, I_RESULT()), fn_pars(f, g), xt)))
            }
        }
    }
    member_unknown(f, t, name, at, to, 0)
    return typed(f, c, n, TY_ERR())
}

// Has a value of type t a field or method of this name?
fn member_in(mut f: Front, mut c: Check, t: int, name: int, n: int) -> bool {
    if f.ty.kind.d[t] == K_VAR() || t == TY_ERR() { return false }
    if f.ty.kind.d[t] == K_NOM() {
        let d = f.ty.a.d[t]
        if f.de.kind.d[d] == D_STRUCT() { sig(f, d) ; if field_find(f, d, name) >= 0 { return true } }
    }
    f.ix.at = f.ast.at.d[n]
    return method_find(f, t, name, c.us.got) > 0
}

fn msg_no_place(mut f: Front, mut c: Check, n: int, t: int, i: int) -> int {
    let x = f.ast.a.d[n]
    let d = err_at(f, 206, n)
    f.dg.got.d[d] = t
    tell_a(f, t)
    say(f, " has no part number ")
    say_int(f, i)
    if f.ty.kind.d[t] == K_TUPLE() {
        why_node(f, d, x)
        say(f, "the parts are numbered from 0 to ")
        say_int(f, tl_len(f.ty, f.ty.a.d[t]) - 1)
        fix(f, d, f.ast.to.d[x], f.ast.to.d[n], 0)
        say(f, ".")
        say_int(f, tl_len(f.ty, f.ty.a.d[t]) - 1)
        return typed(f, c, n, TY_ERR())
    }
    if elem_of(f, t) != 0 {
        fix(f, d, f.ast.to.d[x], f.ast.to.d[n], 1)
        say(f, "[")
        say_int(f, i)
        say(f, "]")
        return typed(f, c, n, elem_of(f, t))
    }
    if f.ty.kind.d[t] == K_NOM() { why(f, d, decl_at(f, f.ty.a.d[t])) ; say_decl(f, f.ty.a.d[t]) }
    if is_opt(f, t) || is_res(f, t) { fix_unwrap(f, c, d, x, t, nom_arg(f, t, 0)) } else { fix_node(f, d, n, 0) ; say_node(f, x) ; say(f, ".?name") }
    return typed(f, c, n, TY_ERR())
}

fn msg_no_generics(mut f: Front, mut c: Check, n: int) -> int {
    let d = err_at(f, 211, n)
    tell_node(f, f.ast.a.d[n])
    say(f, " takes no types in < >")
    fix(f, d, f.ast.to.d[f.ast.a.d[n]], f.ast.to.d[n], 1)
    return typed(f, c, n, TY_ERR())
}

fn msg_renamed(mut f: Front, mut c: Check, fld: int, name: int, real: int) {
    let d = err(f, 205, name_at(f, fld), f.ast.to.d[fld])
    tell_name(f, name)
    say(f, " is called ")
    tell_name(f, real)
    say(f, " here")
    fix(f, d, name_at(f, fld), f.ast.to.d[fld], 1)
    say_name(f, real)
}

// ---- holes ------------------------------------------------------------------------------------------------------------------
fn msg_hole(mut f: Front, mut c: Check, n: int, t: int, want: int) {
    let d = err_at(f, 350, n)
    f.dg.want.d[d] = t
    if want == 0 { say(f, "a hole: nothing says which type is wanted here") } else { say(f, "a hole: ") ; tell_a(f, t) ; say(f, " is wanted here") }
    // A named hole is a hint, never permission to fill it. Look up that name before the
    // nearest locals so it cannot fall off the short list. The journal repeats shadowed names.
    mut visible = ints_new(12)
    mut fits = ints_new(4)
    let hint = f.ast.a.d[n]
    if hint > 0 && hint < c.vis.n { hole_local(f, c, c.vis.d[hint], want, visible, fits) }
    mut i = c.jn.n - 2
    while i >= 0 && (visible.n < 12 || (want != 0 && fits.n < 4)) {
        hole_local(f, c, c.vis.d[c.jn.d[i]], want, visible, fits)
        i -= 2
    }
    for k in irange(0, visible.n) {
        let v = visible.d[k]
        if k == 0 { why_node(f, d, n) ; say(f, "in sight: ") } else { say(f, ", ") }
        say_tick(f)
        say_name(f, f.lo.name.d[v])
        say(f, ": ")
        say_ty(f, f.lo.ty.d[v])
        say_tick(f)
    }
    for k in irange(0, fits.n) {
        fix_node(f, d, n, 0)
        say_name(f, f.lo.name.d[fits.d[k]])
    }
    mut left = 4 - fits.n
    f.ast.b.d[n] = list_of(f.ast, visible, 0)
    f.ast.c.d[n] = list_of(f.ast, fits, 0)
    f.ast.d.d[n] = d + 1
    if want == 0 || left == 0 { return }
    // Functions of the program that give one
    for g in irange(1, f.de.kind.n) {
        if left > 0 && f.de.kind.d[g] == D_FN() && f.de.own.d[g] == 0 && pkg_of(f, g) == f.ix.mpkg.d[c.module] && f.de.state.d[g] >= 2 && g != c.d {
            if c.vis.d[f.de.name.d[g]] != 0 { continue }
            if fn_pars(f, g) == 0 { if ty_head(f.ty, info(f, g, I_RESULT())) == ty_head(f.ty, t) {
                fix_node(f, d, n, 0)
                say_name(f, f.de.name.d[g])
                say(f, "(")
                say_params(f, g, 0)
                say(f, ")")
                left -= 1
            } }
        }
    }
}

fn hole_local(mut f: Front, c: Check, v: int, want: int, mut visible: Ints, mut fits: Ints) {
    if v == 0 || f.lo.kind.d[v] == LK_ERROR() || f.lo.name.d[v] == 0 || f.lo.name.d[v] == NM_WILD() { return }
    for i in irange(0, visible.n) { if visible.d[i] == v { return } }
    if visible.n < 12 { ints_push(visible, v) }
    if want == 0 || fits.n == 4 { return }
    for i in irange(0, fits.n) { if fits.d[i] == v { return } }
    let u = una_find(c, v)
    if u >= 0 && (c.fl.una.d[u + 1] & 1) != 0 { return }
    if hole_fits(f, f.lo.ty.d[v], ty_head(f.ty, want)) { ints_push(fits, v) }
}

fn hole_fits(mut f: Front, h: int, w: int) -> bool {
    if ty_head(f.ty, h) == TY_ERR() || kind_of(f, h) == K_VAR() { return false }
    let mark = trail_open(f)
    let same = unify(f, h, w)
    trail_close(f, mark, false)
    if same { return true }
    let e = elem_of(f, h)
    if e != 0 && kind_of(f, w) == K_RUN() { return ty_head(f.ty, e) == elem_of(f, w) }
    return ty_head(f.ty, w) == TY_STR() && is_string(f, ty_head(f.ty, h))
}

// ---- places ----------------------------------------------------------------------------------------------------------------------
fn msg_not_variable(mut f: Front, mut c: Check, n: int) {
    let d = err_at(f, 407, n)
    tell_node(f, n)
    say(f, " is no variable, so it cannot change")
    let r = f.ast.rf.d[n]
    if rk(r) == RK_DECL() {
        why(f, d, decl_at(f, rnum(r)))
        say_decl(f, rnum(r))
        if f.de.kind.d[rnum(r)] == D_CONST() {
            why_node(f, d, n)
            say(f, "values that change are passed from function to function: as a parameter `mut x: T`, as a field, or shared by tasks in a `static` with a `Mutex` or `Atomic`")
        }
    }
    fix_node(f, d, n, 0)
    say(f, "?variable")
}

fn msg_not_place(mut f: Front, mut c: Check, n: int, x: int, mode: int) {
    // m.get(k).unwrap().x = 1
    if f.ast.k.d[x] == N_CALL() {
        let g = f.ast.a.d[x]
        if f.ast.k.d[g] == N_FIELD() && f.ast.a.d[g] != 0 {
            let inner = f.ast.a.d[g]
            if (f.ast.b.d[g] == NM_UNWRAP() || f.ast.b.d[g] == NM_EXPECT()) && f.ast.k.d[inner] == N_CALL() {
                let h = f.ast.a.d[inner]
                if f.ast.k.d[h] == N_FIELD() { if f.ast.b.d[h] == NM_GET() && f.ast.a.d[h] != 0 && list_len(f.ast, f.ast.b.d[inner]) == 1 {
                    let d1 = err_at(f, 407, x)
                    say(f, "`get` gives a value of its own: changing it does not change ")
                    tell_node(f, f.ast.a.d[h])
                    fix_node(f, d1, x, 1)
                    say_node(f, f.ast.a.d[h])
                    say(f, "[")
                    say_node(f, list_at(f.ast, f.ast.b.d[inner], 0))
                    say(f, "]")
                    return
                } }
            }
        }
    }
    let d = err_at(f, 407, x)
    if f.ast.k.d[x] == N_CALL() { say(f, "the result of this call is a value of its own") } else { say(f, "this is a value without a name") }
    say(f, ": nobody would see the change")
    why_node(f, d, n)
    say(f, "changed here; give the value a name first: `mut v = …`, then change v and use it")
    fix_node(f, d, x, 0)
    say(f, "?variable")
}

// Elements of a [T] do not change. x = the place, obj = the run
fn msg_run_fixed(mut f: Front, mut c: Check, x: int, obj: int, t: int) {
    let v = root_local(f, obj)
    let e = elem_of(f, t)
    if v != 0 && f.ast.k.d[obj] == N_NAME() {
        if f.lo.mu.d[v] == 0 && f.lo.kind.d[v] == LK_VAR() && made_by(c, v) != 0 {
            let from = made_from(f, c, v)
            if from != 0 { if f.ast.k.d[from] == N_REPEAT() || f.ast.k.d[from] == N_ARRAY() { msg_not_mut(f, c, x, v, PL_CHANGE(), false) ; f.lo.mu.d[v] = 1 ; return } }
        }
    }
    let d = err_at(f, 411, x)
    f.dg.got.d[d] = t
    say(f, "the elements of ")
    tell_a(f, t)
    say(f, " can only be read")
    if v != 0 && f.ast.k.d[obj] == N_NAME() {
        let p = f.lo.node.d[v]
        why_node(f, d, p)
        tell_name(f, f.lo.name.d[v])
        say(f, " is declared here")
        if f.lo.kind.d[v] == LK_PARAM() {
            // The caller fixes a callback's signature. Adding mut to
            // this binding alone changes the contract and causes E0336.
            if f.ast.k.d[p] != D_PARAM() {
                say(f, ". The callback receives a read-only view. Use `List.from` for a local copy")
                return
            }
            if f.lo.mu.d[v] == 0 { fix_before(f, d, p, 0) ; say(f, "mut ") }
            return
        }
        if f.ast.k.d[p] == P_BIND() {
            let s = made_by(c, v)
            if s != 0 && !made_alone(f, c, v) { msg_run_part(f, c, d, v, s) ; return }
            mut y = 0
            mut sure = 0
            if s != 0 { if f.ast.k.d[s] == N_LET() {
                y = f.ast.b.d[s]
                // A value nobody else has: whether it is a copy makes no difference
                let k = f.ast.k.d[f.ast.c.d[s]]
                if y != 0 && (k == N_REPEAT() || k == N_ARRAY() || k == N_CALL()) { sure = 1 }
            } }
            if y != 0 { fix_node(f, d, y, sure) ; say(f, "List<") } else { fix_behind(f, d, p, 0) ; say(f, ": List<") }
            say_ty(f, e)
            say(f, ">")
            // Said once
            f.lo.ty.d[v] = nom1(f, LANG_LIST(), e)
        }
        return
    }
    if f.ast.k.d[obj] == N_FIELD() && rk(f.ast.rf.d[obj]) == RK_FIELD() {
        let ot = ty_head(f.ty, f.ast.ty.d[f.ast.a.d[obj]])
        if f.ty.kind.d[ot] == K_NOM() {
            let node = f.de.pool.d[field_rec(f, f.ty.a.d[ot], rnum(f.ast.rf.d[obj])) + FI_NODE()]
            why_node(f, d, node)
            say(f, "the field is declared here; a List has elements that change")
            fix_node(f, d, f.ast.b.d[node], 0)
            say(f, "List<")
            say_ty(f, e)
            say(f, ">")
            return
        }
    }
    why_node(f, d, x)
    say(f, "a `mut [T]`, a `List<T>` or an array in a `mut` variable has elements that change")
}

// The run v is one name of a pattern: the loop asks for places, a `let` gets a copy behind it
fn msg_run_part(mut f: Front, mut c: Check, d: int, v: int, s: int) {
    if f.ast.k.d[s] == N_FOR() {
        if !place_like(f, f.ast.b.d[s]) { return }
        fix_before(f, d, f.ast.b.d[s], 0)
        say(f, "mut ")
        return
    }
    if f.ast.k.d[s] != N_LET() { return }
    fix_behind(f, d, s, 0)
    say_indent(f, f.ast.at.d[s])
    say(f, "mut ")
    say_name(f, f.lo.name.d[v])
    say(f, " = ")
    say_name(f, f.lo.name.d[v])
}

// A new line that begins below the line of `at`
fn say_indent(mut f: Front, at: int) {
    mut b = at
    while b > 0 && f.src.text.d[max2(b - 1, 0)] != 10 { b -= 1 }
    put(f.dg.text, 10)
    while b < at && (f.src.text.d[b] == 32 || f.src.text.d[b] == 9) { put(f.dg.text, f.src.text.d[b]) ; b += 1 }
}

fn msg_text_fixed(mut f: Front, mut c: Check, x: int, t: int) {
    let d = err_at(f, 411, x)
    f.dg.got.d[d] = t
    say(f, "the inside of a text does not change")
    why_node(f, d, x)
    say(f, "make a new text from its parts, or work with bytes: `mut b: List<u8> = s.bytes()`, then `str.from_utf8(b)?`")
    let obj = f.ast.a.d[x]
    let i = list_at(f.ast, f.ast.b.d[x], 0)
    if f.ast.k.d[i] == N_RANGE() || root_local(f, obj) == 0 { return }
    fix_node(f, d, x, 0)
    say_node(f, obj)
    say(f, " = ")
    put(f.dg.text, 102)
    say_quote(f)
    put(f.dg.text, 123)
    say_node(f, obj)
    say(f, "[..")
    say_node(f, i)
    say(f, "]")
    put(f.dg.text, 125)
    say(f, "?text")
    put(f.dg.text, 123)
    say_node(f, obj)
    say(f, "[")
    say_node(f, i)
    say(f, " + 1..]")
    put(f.dg.text, 125)
    say_quote(f)
}

// The container can be read by index only
fn msg_index_fixed(mut f: Front, mut c: Check, x: int, t: int) {
    let d = err_at(f, 411, x)
    f.dg.got.d[d] = t
    say(f, "the elements of ")
    tell_a(f, t)
    say(f, " can only be read by index")
    if f.ty.kind.d[t] == K_NOM() { why(f, d, decl_at(f, f.ty.a.d[t])) ; say_decl(f, f.ty.a.d[t]) }
    let td = f.lang.d[LANG_INDEX_MUT()]
    if td != 0 { why(f, d, decl_at(f, td)) ; say(f, "an impl of IndexMut allows changes") }
}

fn msg_invariant(mut f: Front, mut c: Check, x: int, decl: int) {
    let d = err_at(f, 412, x)
    say(f, "the fields of ")
    tell_name(f, f.de.name.d[decl])
    say(f, " change only inside of its own functions, because it promises an invariant")
    let list = dec(f.ast, f.de.node.d[decl], R_CLAUSES())
    if list != 0 { why_node(f, d, list_at(f.ast, list, 0)) ; tell_node(f, list_at(f.ast, list, 0)) }
    why(f, d, decl_at(f, decl))
    say(f, "put a function with `mut self` between its braces, or into an impl in the same file")
}

fn msg_str_grows(mut f: Front, mut c: Check, n: int, p: int) {
    let d = err_at(f, 347, n)
    let v = root_local(f, p)
    say(f, "a `str` does not grow, a `String` does")
    if v != 0 && f.ast.k.d[p] == N_NAME() {
        let q = f.lo.node.d[v]
        why_node(f, d, q)
        tell_name(f, f.lo.name.d[v])
        say(f, " is a `str` since here")
        let s = made_by(c, v)
        if made_alone(f, c, v) {
            let y = f.ast.b.d[s]
            if y != 0 { fix_node(f, d, y, 0) ; say(f, "String") } else { fix_behind(f, d, q, 0) ; say(f, ": String") }
        }
        if f.ast.k.d[q] == D_PARAM() && f.ast.b.d[q] != 0 { fix_node(f, d, f.ast.b.d[q], 0) ; say(f, "String") ; return }
    }
    // p += v always works as p = p + v
    fix_node(f, d, n, 0)
    say_node(f, p)
    say(f, " = ")
    say_node(f, p)
    say(f, " + ")
    say_operand(f, f.ast.c.d[n])
}

// x += v where the result does not fit into x
fn msg_into(mut f: Front, mut c: Check, n: int, p: int, t: int, u: int, op: int) {
    let v = f.ast.c.d[n]
    if is_float_ty(t) {
        // f32 += f64
        let d1 = err_at(f, 308, v)
        f.dg.want.d[d1] = t
        f.dg.got.d[d1] = u
        say(f, "an `f64` is rounded where ")
        tell_a(f, t)
        say(f, " is wanted; that is written")
        why_node(f, d1, p)
        tell_node(f, p)
        say(f, " is ")
        tell_a(f, t)
        fix_node(f, d1, v, 1)
        say_ty(f, t)
        say(f, "(")
        say_node(f, v)
        say(f, ")")
        return
    }
    let d = err_at(f, 308, n)
    f.dg.want.d[d] = t
    f.dg.got.d[d] = u
    tell_node(f, p)
    say(f, " is ")
    tell_a(f, t)
    say(f, " and cannot hold the ")
    tell_ty(f, u)
    say(f, " that ")
    say_op(f, op)
    say(f, " gives here")
    let root = root_local(f, p)
    if root != 0 && f.ast.k.d[p] == N_NAME() {
        why_node(f, d, f.lo.node.d[root])
        say(f, "declared here")
        if fix_start(f, c, d, root) {
            // One message is enough for all floats that follow
            f.lo.ty.d[root] = u
            return
        }
        if made_alone(f, c, root) && f.ast.b.d[made_by(c, root)] == 0 {
            let x = fix_behind(f, d, f.lo.node.d[root], 0)
            say(f, ": f64")
            fix_title(f, x)
            say(f, "it is a float from the beginning")
        }
    }
    let y = fix_node(f, d, n, 0)
    say_node(f, p)
    say(f, " = ")
    say_ty(f, t)
    say(f, "(")
    say_node(f, p)
    say(f, " ")
    put_op(f.dg.text, op)
    say(f, " ")
    say_operand(f, v)
    say(f, ")")
    fix_title(f, y)
    say(f, "cut off behind the point")
}

// ---- indices ----------------------------------------------------------------------------------------------------------------------------
fn msg_index_back(mut f: Front, mut c: Check, n: int, i: int) {
    let d = err_at(f, 329, i)
    say(f, "positions begin with 0 and are never negative; `^` counts from the end")
    fix_node(f, d, i, 0)
    say(f, "^")
    say_node(f, f.ast.b.d[i])
}

fn msg_index_text(mut f: Front, mut c: Check, n: int, x: int, i: int) {
    let d = err_at(f, 329, n)
    say(f, "a text is not indexed by a single position: a character may have several bytes")
    let x1 = fix(f, d, f.ast.to.d[x], f.ast.to.d[n], 0)
    say(f, ".byte_at(")
    say_node(f, i)
    say(f, ")")
    fix_title(f, x1)
    say(f, "the byte at this position, fast")
    let x2 = fix(f, d, f.ast.to.d[x], f.ast.to.d[n], 0)
    say(f, ".chars().nth(")
    say_node(f, i)
    say(f, ")")
    fix_title(f, x2)
    say(f, "the character with this number, an option")
}

fn msg_rank(mut f: Front, mut c: Check, n: int, t: int, rank: int, count: int) {
    let d = err_at(f, 329, n)
    f.dg.got.d[d] = t
    say(f, "this tensor has ")
    say_count(f, rank, "dimension")
    say(f, ", here are ")
    say_count(f, count, "index")
    let list = f.ast.b.d[n]
    fix(f, d, f.ast.at.d[list_at(f.ast, list, 0)], f.ast.to.d[list_at(f.ast, list, count - 1)], 0)
    for i in irange(0, rank) { if i > 0 { say(f, ", ") } ; say_node(f, list_at(f.ast, list, i)) }
}

fn msg_no_index(mut f: Front, mut c: Check, n: int, x: int, t: int) -> int {
    let list = f.ast.b.d[n]
    let i = list_at(f.ast, list, 0)
    let k = f.ty.kind.d[t]
    // Native code outside of native packages is reported at the type
    if k == K_PTR() && !is_native(f, f.ix.mpkg.d[c.module]) { return typed(f, c, n, TY_ERR()) }
    let d = err_at(f, 329, n)
    f.dg.got.d[d] = t
    tell_a(f, t)
    say(f, " is not indexed")
    if k == K_TUPLE() && f.ast.k.d[i] == N_INT() && list_len(f.ast, list) == 1 {
        let part = f.ast.a.d[i]
        if part < tl_len(f.ty, f.ty.a.d[t]) {
            fix(f, d, f.ast.to.d[x], f.ast.to.d[n], 1)
            say(f, ".")
            say_int(f, part)
            return typed(f, c, n, tl_at(f.ty, f.ty.a.d[t], part))
        }
    }
    if k == K_NOM() {
        let decl = f.ty.a.d[t]
        if is_opt(f, t) || is_res(f, t) { fix_unwrap(f, c, d, x, t, nom_arg(f, t, 0)) ; return typed(f, c, n, TY_ERR()) }
        if f.de.kind.d[decl] == D_STRUCT() && f.ast.k.d[i] == N_STR() {
            // person["name"]
            let name = name_of(f.nm, f.src.lits.d, f.ast.a.d[i], f.ast.b.d[i])
            let j = field_find(f, decl, name)
            if j >= 0 {
                fix(f, d, f.ast.to.d[x], f.ast.to.d[n], 1)
                say(f, ".")
                say_name(f, name)
                return typed(f, c, n, ty_head(f.ty, field_type(f, t, decl, field_rec(f, decl, j))))
            }
        }
        why(f, d, decl_at(f, decl))
        say_decl(f, decl)
    }
    return typed(f, c, n, TY_ERR())
}

// A chain (map, split, chars) of elements v is used like a list: it is collected where its variable is made, or at its end
fn msg_collect(mut f: Front, mut c: Check, x: int, t: int, v: int) -> int {
    let list = nom1(f, LANG_LIST(), v)
    mut end = x
    mut local1 = 0
    if f.ast.k.d[x] == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL() {
        let from = made_from(f, c, rnum(f.ast.rf.d[x]))
        if from != 0 && made_alone(f, c, rnum(f.ast.rf.d[x])) { end = from ; local1 = rnum(f.ast.rf.d[x]) }
    }
    let d = err_at(f, 329, x)
    f.dg.got.d[d] = t
    say(f, "the elements are computed one after the other; to be used by position they are collected in a List")
    if end != x { why_node(f, d, end) ; say(f, "the value is made here") }
    if is_tight(f, end) { fix_behind(f, d, end, 1) } else { fix_node(f, d, end, 1) ; say_operand(f, end) }
    say(f, ".collect()")
    if local1 != 0 { f.lo.ty.d[local1] = list ; f.ast.ty.d[f.lo.node.d[local1]] = list }
    typed(f, c, x, list)
    return list
}

// ---- loops --------------------------------------------------------------------------------------------------------------------------------
fn msg_no_loop_over(mut f: Front, mut c: Check, s: int, t: int) {
    let d = err_at(f, 328, s)
    f.dg.got.d[d] = t
    tell_a(f, t)
    say(f, " is nothing a loop can run over")
    if is_text(f, t) {
        fix_behind(f, d, s, 1)
        say(f, ".chars()")
        return
    }
    if is_int_ty(t) || var_class(f, t) == VC_INT() {
        fix_before(f, d, s, 0)
        say(f, "0..")
        return
    }
    if is_opt(f, t) || is_res(f, t) { fix_unwrap(f, c, d, s, t, nom_arg(f, t, 0)) ; return }
    if f.ty.kind.d[t] == K_NOM() {
        // The first field that is a sequence
        let decl = f.ty.a.d[t]
        why(f, d, decl_at(f, decl))
        say_decl(f, decl)
        if f.de.kind.d[decl] == D_STRUCT() {
            for i in irange(0, info(f, decl, I_NFIELDS())) {
                let r = field_rec(f, decl, i)
                if elem_of(f, f.de.pool.d[r + FI_TYPE()]) != 0 && f.de.pool.d[r + FI_NAME()] != 0 && field_near(f, c, decl, r) {
                    fix_behind(f, d, s, 0)
                    say(f, ".")
                    say_name(f, f.de.pool.d[r + FI_NAME()])
                    return
                }
            }
        }
        if f.lang.d[LANG_ITER()] != 0 { why(f, d, decl_at(f, f.lang.d[LANG_ITER()])) ; say(f, "an impl of Iter or Seq, or a method iter() makes a loop possible") }
    }
}

fn msg_no_loop_mut(mut f: Front, mut c: Check, s: int, t: int) {
    let d = err_at(f, 328, s)
    f.dg.got.d[d] = t
    tell_a(f, t)
    say(f, " has no elements that a loop can change")
    fix(f, d, f.ast.at.d[s], f.ast.at.d[f.ast.a.d[s]], 0)
}

fn msg_no_loop(mut f: Front, mut c: Check, n: int, label: int) {
    let d = err_at(f, 333, n)
    if label != 0 { say(f, "no loop around this place has the label ") ; tell_name(f, label) } else { say(f, "there is no loop around this place") }
    if c.clo > 0 { why_node(f, d, f.lo.node.d[c.clo]) ; say(f, "this closure is a function of its own: `return` leaves it") ; fix_node(f, d, n, 0) ; say(f, "return") ; return }
    if c.clo < 0 { why_node(f, d, 0 - c.clo) ; say(f, "the block runs as something of its own and gives its value when it ends") }
    fix_node(f, d, n, 0)
    if label == 0 { say(f, "return") } else { if f.ast.k.d[n] == N_BREAK() { say(f, "break") } else { say(f, "continue") } }
}

// Where the word `for` of a loop with `par` begins
fn for_at(f: Front, loop1: int) -> int {
    let to = f.ast.at.d[f.ast.a.d[loop1]]
    mut p = to - 4
    while p > f.ast.at.d[loop1] {
        if f.src.text.d[p] == 102 && f.src.text.d[p + 1] == 111 && f.src.text.d[p + 2] == 114 { return p }
        p -= 1
    }
    return f.ast.at.d[loop1]
}

fn say_leaver(mut f: Front, n: int) {
    let k = f.ast.k.d[n]
    if k == N_TRY() { say(f, "`?`") ; return }
    if k == N_RETURN() { say(f, "`return`") ; return }
    if k == N_BREAK() { say(f, "`break`") ; return }
    say(f, "`continue`")
}

// The rounds of a `par for` run at the same time: none can end the others
fn msg_leaves_par(mut f: Front, mut c: Check, n: int, loop1: int) {
    mut at = f.ast.at.d[n]
    if f.ast.k.d[n] == N_TRY() { at = f.ast.to.d[f.ast.a.d[n]] }
    let d = err(f, 702, at, f.ast.to.d[n])
    say_leaver(f, n)
    say(f, " cannot leave a `par for`: its rounds run at the same time")
    why_node(f, d, loop1)
    say(f, "the loop begins here; collect a result for each round and look at them behind the loop")
    let k = f.ast.k.d[n]
    if k == N_BREAK() || (k == N_RETURN() && f.ast.a.d[n] == 0) { let y = fix_node(f, d, n, 0) ; say(f, "continue") ; fix_title(f, y) ; say(f, "end only this round") }
    let from = f.ast.at.d[loop1]
    if f.src.text.d[from] == 112 {
        let x = fix(f, d, from, for_at(f, loop1), 0)
        fix_title(f, x)
        say(f, "run one round after the other")
    }
}

// `break` inside of attempt { ... } or spawn { ... }
fn msg_leaves_own(mut f: Front, mut c: Check, n: int) {
    let d = err_at(f, 702, n)
    say_leaver(f, n)
    say(f, " cannot leave this block: it runs as something of its own and gives its value when it ends")
    why_node(f, d, 0 - c.clo)
    say(f, "the block begins here; let it give a value that says what to do, and look at it behind the block")
    let x = fix_node(f, d, n, 0)
    say(f, "return Err(")
    put(f.dg.text, 34)
    say(f, "stop")
    put(f.dg.text, 34)
    say(f, ")")
    fix_title(f, x)
    say(f, "end the block with an error")
}

fn msg_break_value(mut f: Front, mut c: Check, n: int, loop1: int) {
    let v = f.ast.b.d[n]
    let d = err_at(f, 333, n)
    say(f, "only a `loop` has a value; this one can also end without a `break`")
    why_node(f, d, loop1)
    say(f, "the loop begins here; put the value into a variable that is declared in front of it")
    fix_node(f, d, n, 0)
    say(f, "?result = ")
    say_node(f, v)
    put(f.dg.text, 10)
    say(f, "break")
}

fn msg_break_empty(mut f: Front, mut c: Check, n: int, t: int) {
    let d = err_at(f, 333, n)
    say(f, "the other breaks of this loop give ")
    tell_a(f, t)
    fix_behind(f, d, n, 0)
    say(f, " ?value")
}

// ---- results ----------------------------------------------------------------------------------------------------------------------------------
fn msg_contract_leaves(mut f: Front, mut c: Check, n: int) {
    let d = err_at(f, 601, n)
    say(f, "a clause of a contract is a condition; nothing leaves the function from it")
    fix_node(f, d, n, 0)
    say(f, "?condition")
}

fn msg_return_empty(mut f: Front, mut c: Check, n: int, r: int) {
    let d = err_at(f, 331, n)
    f.dg.want.d[d] = r
    tell_a(f, r)
    say(f, " is returned from here")
    msg_ret_why(f, c, d)
    fix_behind(f, d, n, 0)
    say(f, " ?value")
}

fn msg_return_value(mut f: Front, mut c: Check, n: int, v: int, t: int) {
    let d = err_at(f, 331, v)
    f.dg.got.d[d] = t
    say(f, "this function returns nothing, but here is ")
    tell_a(f, t)
    msg_ret_why(f, c, d)
    if c.clo == 0 && c.d > 0 { if f.de.kind.d[c.d] == D_FN() { fix_result(f, d, c.d, t) } }
    let x = fix(f, d, f.ast.at.d[n] + 6, f.ast.to.d[n], 0)
    fix_title(f, x)
    say(f, "return without the value")
}

// Writes -> T behind the parameters
fn fix_result(mut f: Front, d: int, g: int, t: int) {
    if (dec(f.ast, f.de.node.d[g], R_FLAGS()) & RF_SCRIPT()) != 0 { return }
    let at = sig_end(f, g)
    let x = fix(f, d, at, at, 0)
    say(f, " -> ")
    say_filled(f, ty_shown(f, t))
    fix_title(f, x)
    say(f, "the function has a result")
}

// The type a constant will have when nothing else is wanted
fn ty_shown(mut f: Front, ty: int) -> int {
    let t = ty_full(f.ty, ty)
    let class = var_class(f, t)
    if class == VC_INT() { return TY_INT() }
    if class == VC_FLOAT() { return TY_F64() }
    if f.ty.kind.d[t] == K_ARR() { return ty_run(f.ty, ty_shown(f, f.ty.a.d[t])) }
    return t
}

// The branches of an if or match have values of different types: pairs (node, type) from c.work.d[base] on
fn msg_arms(mut f: Front, mut c: Check, base: int) {
    let last = c.work.n - 2
    let n = c.work.d[last]
    let h = ty_head(f.ty, c.work.d[last + 1])
    // The last one before it that has a type of its own
    mut i = base
    while i < last && (ty_head(f.ty, c.work.d[i + 1]) == TY_NEVER() || ty_head(f.ty, c.work.d[i + 1]) == h) { i += 2 }
    let w = ty_head(f.ty, c.work.d[i + 1])
    msg_mismatch(f, c, n, h, w, WHY_OTHER(), c.work.d[i])
}

fn msg_no_else(mut f: Front, mut c: Check, n: int, t: int) {
    let to = f.ast.to.d[n]
    let d = err(f, 332, f.ast.at.d[n], f.ast.at.d[n] + 2)
    f.dg.want.d[d] = t
    say(f, "this `if` gives no value when its condition is false")
    why_node(f, d, f.ast.b.d[n])
    tell_a(f, t)
    say(f, " is wanted here")
    fix(f, d, to, to, 0)
    say(f, " else { ?value }")
}

// The elements of a list have different types; pairs (node, type) from c.work.d[base] on
fn msg_elements(mut f: Front, mut c: Check, n: int, base: int) {
    let last = c.work.n - 2
    let a = ty_head(f.ty, c.work.d[base + 1])
    let b = ty_head(f.ty, c.work.d[last + 1])
    let tr = common_trait(f, a, b)
    if tr == 0 { msg_mismatch(f, c, c.work.d[last], b, a, WHY_OTHER(), c.work.d[base]) ; return }
    let d = err_at(f, 308, n)
    f.dg.want.d[d] = a
    f.dg.got.d[d] = b
    say(f, "the elements are of different types, ")
    tell_ty(f, a)
    say(f, " and ")
    tell_ty(f, b)
    why(f, d, decl_at(f, tr))
    say(f, "both have the trait ")
    tell_name(f, f.de.name.d[tr])
    say(f, ", so they fit into a List<dyn ")
    tell_name(f, f.de.name.d[tr])
    say(f, ">: write this type at the variable")
}

// A trait of the program that both types implement
fn common_trait(mut f: Front, a: int, b: int) -> int {
    if f.ty.kind.d[a] != K_NOM() || f.ty.kind.d[b] != K_NOM() || a == b { return 0 }
    for i in irange(0, f.ix.impls.n) {
        let m = f.ix.impls.d[i]
        if pkg_of(f, m) != 1 && dec(f.ast, f.de.node.d[m], R_TRAIT()) != 0 {
            sig(f, m)
            let t = info(f, m, I_TRAIT())
            if t != 0 && info(f, m, I_SELF()) == a { if bound_ok(f, b, t) { return f.ty.a.d[t] } }
        }
    }
    return 0
}

// The last expression of a block whose value is dropped
fn drop_tail(mut f: Front, mut c: Check, n: int, last: int, t: int, wk: int) {
    let h = ty_head(f.ty, t)
    if h == TY_UNIT() || h == TY_NEVER() || h == TY_ERR() { return }
    if c.d > 0 && c.clo == 0 && !is_res(f, h) {
        let node = f.de.node.d[c.d]
        if f.ast.k.d[node] == D_FN() && dec(f.ast, node, R_BODY()) == n && dec(f.ast, node, R_RESULT()) == 0 && (dec(f.ast, node, R_FLAGS()) & RF_SCRIPT()) == 0 {
            let k = f.ast.k.d[last]
            if k != N_CALL() && k != N_IF() && k != N_MATCH() && k != N_BLOCK() && k != N_TRY() && k != N_SPAWN() && f.de.name.d[c.d] != NM_MAIN() {
                // fn f(a: int) { a + 1 }
                let d = err_at(f, 331, last)
                f.dg.got.d[d] = h
                say(f, "this value would be the result, but the function returns nothing")
                fix_result(f, d, c.d, h)
                return
            }
        }
    }
    drop_value(f, c, last, t)
}

// ---- notes ----------------------------------------------------------------------------------------------------------------------------------------
fn note_sure(mut f: Front, mut c: Check, p: int) {
    let d = err_at(f, 1403, p)
    say(f, "this pattern matches every value of its type, so the other way is never taken")
    why_node(f, d, p)
    say(f, "its type is ")
    tell_ty(f, f.ast.ty.d[p])
}

fn note_unit(mut f: Front, mut c: Check, p: int, v: int) {
    let d = err_at(f, 1404, p)
    say(f, "there is no value to keep: ")
    tell_node(f, v)
    say(f, " gives nothing")
    // let u = f() becomes f()
    if f.ast.k.d[p] == P_BIND() && f.ast.at.d[p] > 4 { if has_let(f, f.ast.at.d[p] - 4) { fix(f, d, f.ast.at.d[p] - 4, f.ast.at.d[v], 0) } }
}

fn note_unreachable(mut f: Front, mut c: Check, n: int) {
    // The answer behind the body of a test with inputs: nobody has written it (check_test.r)
    if f.ast.k.d[n] == N_CALL() { if f.ast.at.d[f.ast.a.d[n]] == f.ast.at.d[n] && f.ast.to.d[f.ast.a.d[n]] == f.ast.to.d[n] { return } }
    let d = err_at(f, 1402, n)
    say(f, "this is never reached")
    why_node(f, d, n)
    say(f, "every way before it leaves the block")
}

fn note_arm(mut f: Front, mut c: Check, p: int) {
    let d = err_at(f, 1403, p)
    say(f, "this arm catches nothing: the arms above it take all its values")
    fix_node(f, d, p, 0)
}

// ---- closures, formats --------------------------------------------------------------------------------------------------------------------------------
fn msg_closure_type(mut f: Front, mut c: Check, p: int, t: int, w: int) {
    let y = f.ast.b.d[p]
    let d = err_at(f, 308, y)
    f.dg.want.d[d] = w
    f.dg.got.d[d] = t
    say(f, "this closure is called with ")
    tell_a(f, w)
    say(f, ", not with ")
    tell_a(f, t)
    fix(f, d, f.ast.to.d[f.ast.a.d[p]], f.ast.to.d[y], 0)
}

fn msg_closure_mut(mut f: Front, mut c: Check, p: int) {
    let d = err_at(f, 336, p)
    say(f, "the closure gets a value here, not a place that it could change")
    let q = f.ast.a.d[p]
    fix(f, d, f.ast.at.d[p], f.ast.at.d[q], 0)
}

fn msg_format(mut f: Front, mut c: Check, p: int, x: int, t: int, text: str) {
    let d = err_at(f, 337, p)
    f.dg.got.d[d] = t
    say(f, text)
    say(f, "; this is ")
    tell_a(f, t)
    fix(f, d, f.ast.to.d[x], f.ast.to.d[p], 0)
}
