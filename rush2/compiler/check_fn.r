// Closures, `?`, tasks, and the values that are written with brackets: tuples, arrays, texts with values.

// ---- closures ------------------------------------------------------------------------------------------------------
// A closure has a number in f.lo. The names inside of it have the owner -number; `caps` collects the outer names it uses.
fn ck_closure(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let q = local_new(f, c, 0, n, 0, 0, LK_CLOSURE())
    f.ast.d.d[n] = q
    mut known = 0
    if want != 0 {
        let w = want_inner(f, want)
        if f.ty.kind.d[w] == K_FN() || f.ty.kind.d[w] == K_DFN() { known = w }
    }
    return closure_read(f, c, n, q, known)
}

// Use the checked value once, at its position in the argument list:
// { let $receiver = make_layer(); |x| $receiver(x) }. In particular an
// index or a constructor need not be pure, even for an empty iterator.
// The real closure checker owns the signature, rights and captures.
fn call_as_fn(mut f: Front, mut c: Check, n: int, t: int, w: int, wk: int, wa: int) -> int {
    if n == 0 || f.ast.cv.d[n] != 0 { return 0 }
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    f.ix.at = at
    let mark = trail_open(f)
    let count = method_find(f, t, name_of_str(f.nm, "call"), c.us.got)
    trail_close(f, mark, false)
    if count != 1 { return 0 }
    let d = c.us.got.d[0]
    if f.de.kind.d[d] != D_FN() { return 0 }
    sig(f, d)
    if !has_self(f, d) || param_mut(f, d, 0) { return 0 }
    // Only the function type at the call site can grant a mutable
    // argument. Never invent a loan of an ordinary value or of self.
    let ps = f.ty.a.d[w]
    for i in irange(0, min2(tl_len(f.ty, ps), info(f, d, I_NPAR()) - 1)) {
        if param_mut(f, d, i + 1) {
            let k = kind_of(f, tl_at(f.ty, ps, i))
            if k != K_MUT() && k != K_MRUN() { return 0 }
        }
    }

    let value = node4(f.ast, f.ast.k.d[n], at, to, f.ast.a.d[n], f.ast.b.d[n], f.ast.c.d[n], f.ast.d.d[n])
    refer(f, c, value, f.ast.rf.d[n], t)
    // Late resolution must still visit the original method's type arguments.
    if f.ast.xt.d[n] != 0 {
        f.ast.xt.d[value] = f.ast.xt.d[n]
        ints_push(c.us.insts, value)
    }
    let name = name_of_str(f.nm, "$receiver")
    let pat = node4(f.ast, P_BIND(), at, to, name, 0, 0, 1)
    let decl = node3(f.ast, N_LET(), at, to, pat, 0, value)
    let receiver = node3(f.ast, N_NAME(), at, to, name, 0, 0)
    let fun = node(f.ast, N_CLOSURE(), at, to)
    f.ast.k.d[n] = N_BLOCK()
    f.ast.a.d[n] = list_one(f.ast, decl)
    f.ast.b.d[n] = fun
    f.ast.c.d[n] = 0
    f.ast.d.d[n] = 1
    f.ast.rf.d[n] = 0
    f.ast.xt.d[n] = 0
    let open = scope_in(c)
    let v = local_new(f, c, name, pat, t, 0, LK_VAR())
    local_show(f, c, v)
    refer(f, c, pat, ref_make(RK_LOCAL(), v), t)
    locals_from(f, c, v, decl)
    // A dyn fn must copy its environment before the temporary leaves scope.
    let raw = call_closure(f, c, fun, w, receiver, d)
    let result = convert(f, c, fun, raw, w, wk, wa)
    scope_out(f, c, open)
    return typed(f, c, n, result)
}

fn call_closure(mut f: Front, mut c: Check, n: int, w: int, receiver: int, d: int) -> int {
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    let arity = tl_len(f.ty, f.ty.a.d[w])
    mut ps = ints_new(arity + 1)
    mut args = ints_new(arity + 1)
    for i in irange(0, arity) {
        mut b = bytes_new(16)
        put_str(b, "$call")
        put_int(b, i)
        let name = name_of(f.nm, b.d, 0, b.n)
        let pat = node4(f.ast, P_BIND(), at, to, name, 0, 0, 1)
        let change = i + 1 < info(f, d, I_NPAR()) && param_mut(f, d, i + 1)
        ints_push(ps, node3(f.ast, N_CPAR(), at, to, pat, 0, b2i(change)))
        mut x = node3(f.ast, N_NAME(), at, to, name, 0, 0)
        if change { x = node3(f.ast, N_MUT(), at, to, x, 0, 0) }
        ints_push(args, node3(f.ast, N_ARG(), at, to, x, 0, 0))
    }
    // Adding the call can reallocate the node tables.
    let body = node3(f.ast, N_CALL(), at, to, receiver, list_of(f.ast, args, 0), 1)
    f.ast.a.d[n] = list_of(f.ast, ps, 0)
    f.ast.b.d[n] = 0
    f.ast.c.d[n] = body
    return ck_closure(f, c, n, w)
}

// The types of the parameters: written, wanted, or unknown. The type of the closure with the result `r`
fn closure_head(mut f: Front, mut c: Check, n: int, known: int, r: int) -> int {
    let ps = f.ast.a.d[n]
    let count = list_len(f.ast, ps)
    mut want = 0
    if known != 0 { want = f.ty.a.d[known] }
    if known != 0 && tl_len(f.ty, want) != count { want = closure_count(f, c, n, want, count) }
    let base = f.ix.stk.n
    for i in irange(0, count) {
        let p = list_at(f.ast, ps, i)
        mut w = 0
        mut lends = false
        if want != 0 && i < tl_len(f.ty, want) {
            w = ty_head(f.ty, tl_at(f.ty, want, i))
            if f.ty.kind.d[w] == K_MUT() { w = ty_head(f.ty, f.ty.a.d[w]) ; lends = true }
        }
        mut t = w
        if f.ast.b.d[p] != 0 {
            t = ck_type(f, c, f.ast.b.d[p])
            if f.ty.kind.d[t] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[t]) ; f.ast.c.d[p] = 1 }
            if w != 0 && t != TY_ERR() && w != TY_ERR() { if !unify(f, t, w) { msg_closure_type(f, c, p, t, w) } }
        }
        if t == 0 { t = fresh(f, VC_ANY(), p) }
        if f.ast.c.d[p] == 1 && w != 0 && !lends && f.ty.kind.d[w] != K_MRUN() { msg_closure_mut(f, c, p) }
        typed(f, c, p, t)
        if lends || (f.ast.c.d[p] == 1 && w == 0) { ints_push(f.ix.stk, ty_make(f.ty, K_MUT(), t, 0)) } else { ints_push(f.ix.stk, t) }
    }
    return ty_make(f.ty, K_FN(), stk_list(f, base), r)
}

// The number of parameters is not the wanted one. |k, v| where one pair arrives: the pair is meant to be taken apart
fn closure_count(mut f: Front, mut c: Check, n: int, want: int, count: int) -> int {
    let ps = f.ast.a.d[n]
    let has = tl_len(f.ty, want)
    let x = err(f, 336, f.ast.at.d[n], closure_bar(f, n))
    say(f, "this closure has ")
    say_count(f, count, "parameter")
    say(f, ", it is called with ")
    say_count(f, has, "value")
    if has > 0 { f.dg.want.d[x] = tl_at(f.ty, want, 0) }
    if has == 1 && count > 1 {
        let t = ty_head(f.ty, tl_at(f.ty, want, 0))
        if f.ty.kind.d[t] == K_TUPLE() { if tl_len(f.ty, f.ty.a.d[t]) == count {
            why(f, x, f.ast.at.d[n])
            say(f, "the value is ")
            tell_a(f, t)
            say(f, "; a pattern in parentheses takes it apart")
            let a = f.ast.at.d[list_at(f.ast, ps, 0)]
            let b = f.ast.to.d[list_at(f.ast, ps, count - 1)]
            fix(f, x, a, b, 1)
            say(f, "(")
            say_source(f, a, b)
            say(f, ")")
            return f.ty.a.d[t]
        } }
    }
    fix(f, x, f.ast.at.d[n], closure_bar(f, n), 0)
    say(f, "|")
    for i in irange(0, has) {
        if i > 0 { say(f, ", ") }
        if i < count { say_source(f, f.ast.at.d[list_at(f.ast, ps, i)], f.ast.to.d[list_at(f.ast, ps, i)]) } else { say(f, "_") }
    }
    say(f, "|")
    return want
}

// The end of the parameters of closure n
fn closure_bar(f: Front, n: int) -> int {
    mut p = f.ast.at.d[n] + 1
    let ps = f.ast.a.d[n]
    let count = list_len(f.ast, ps)
    if count > 0 { p = f.ast.to.d[list_at(f.ast, ps, count - 1)] }
    while p < f.ast.to.d[n] && f.src.text.d[p] != 124 { p += 1 }
    return p + 1
}

// Reads the closure n with number q. known = the type it should have, perhaps with unknown parts
fn closure_read(mut f: Front, mut c: Check, n: int, q: int, known: int) -> int {
    mut r = 0
    if known != 0 { r = f.ty.b.d[known] }
    if f.ast.b.d[n] != 0 {
        let written = ck_type(f, c, f.ast.b.d[n])
        if r != 0 { if !unify(f, written, r) { msg_mismatch(f, c, f.ast.b.d[n], written, ty_head(f.ty, r), WHY_CLOSURE(), n) } }
        r = written
    }
    let head = closure_head(f, c, n, known, TY_UNIT())
    let own = c.own
    let clo = c.clo
    let ret = c.ret
    let retn = c.retn
    let caps = c.us.caps.n
    let moved = c.us.mp.moves.n
    c.own = 0 - q
    c.clo = q
    c.retn = n
    c.ret = 0
    if r != 0 { if var_class(f, ty_head(f.ty, r)) != VC_ANY() { c.ret = r } }
    let open = reach_open(c)
    let logfrom = c.us.log.n
    let seqfrom = c.us.seq
    let mark = scope_in(c)
    closure_names(f, c, n)
    let res = closure_body(f, c, n, r)
    uses_round(c, logfrom, seqfrom, c.loopnow != 0 || clo != 0)
    scope_out(f, c, mark)
    reach_back(c, open)
    c.fl.snap.n = open
    c.own = own
    c.clo = clo
    c.ret = ret
    c.retn = retn
    closure_caps(f, c, n, q, caps)
    alive_made(c, q, n, moved)
    if clo > 0 && c.us.chnode.d[q - c.lo0] != 0 { closure_notes(f, c, clo, c.us.copyof.d[q - c.lo0], c.us.chnode.d[q - c.lo0]) }
    let t = ty_make(f.ty, K_FN(), f.ty.a.d[head], res)
    f.lo.ty.d[q] = t
    return typed(f, c, n, t)
}

fn closure_names(mut f: Front, mut c: Check, n: int) {
    let ps = f.ast.a.d[n]
    for i in irange(0, list_len(f.ast, ps)) {
        let p = list_at(f.ast, ps, i)
        let t = f.ast.ty.d[p]
        let from = f.lo.name.n
        c.patmu = f.ast.c.d[p]
        if !check_pattern(f, c, f.ast.a.d[p], t, 0) { msg_refutable(f, c, n, f.ast.a.d[p], ty_head(f.ty, t)) }
        c.patmu = 0
        for v in irange(from, f.lo.name.n) { f.lo.kind.d[v] = LK_PARAM() }
    }
}

// The body; r = wanted result or 0. Returns the type of the result
// |t| t.id = id where a bool is wanted: `==` was meant. The assignment becomes the comparison, so nothing else is said about it
fn compare_meant(mut f: Front, body: int) {
    if f.ast.k.d[body] != N_BLOCK() || f.ast.b.d[body] != 0 || list_len(f.ast, f.ast.a.d[body]) != 1 { return }
    let s = list_at(f.ast, f.ast.a.d[body], 0)
    if f.ast.k.d[s] != N_ASSIGN() || f.ast.b.d[s] != 0 { return }
    let place = f.ast.a.d[s]
    mut p = f.ast.to.d[place]
    while p < f.ast.at.d[f.ast.c.d[s]] && f.src.text.d[p] != 61 { p += 1 }
    if f.src.text.d[p] != 61 { return }
    let d = err(f, 205, p, p + 1)
    say(f, "`=` gives a new value; two values are compared with `==`")
    fix(f, d, p, p + 1, 1)
    say(f, "==")
    f.ast.k.d[s] = N_BIN()
    f.ast.a.d[s] = OP_EQ()
    f.ast.b.d[s] = place
    f.ast.a.d[body] = 0
    f.ast.b.d[body] = s
}

fn closure_body(mut f: Front, mut c: Check, n: int, r: int) -> int {
    let body = f.ast.c.d[n]
    if r != 0 {
        let h = ty_head(f.ty, r)
        if h == TY_BOOL() { compare_meant(f, body) }
        if h == TY_UNIT() {
            c.unused = body
            let u = check_hint(f, c, body, 0)
            if f.ast.k.d[body] != N_BLOCK() && f.ast.k.d[body] != N_IF() && f.ast.k.d[body] != N_MATCH() { drop_value(f, c, body, u) }
            return h
        }
        if var_class(f, h) != VC_ANY() {
            check_to(f, c, body, r, WHY_CLOSURE(), n)
            return h
        }
    }
    mut t = check_hint(f, c, body, 0)
    if c.ret != 0 {
        // return or ? inside has decided already
        convert(f, c, body, t, c.ret, WHY_CLOSURE(), n)
        t = c.ret
    }
    if r != 0 { if !unify(f, r, t) { convert(f, c, body, t, r, WHY_CLOSURE(), n) } }
    return t
}

// The outer variables closure q uses, each once. What an inner closure uses stays in the list for the outer one
fn closure_caps(mut f: Front, mut c: Check, n: int, q: int, from: int) {
    let base = c.out.n
    for i in irange(from, c.us.caps.n) {
        let v = c.us.caps.d[i]
        if v < q {
            mut seen = false
            let x = v - c.lo0
            if c.us.capof.d[x] == q { seen = true }
            c.us.capof.d[x] = q
            if !seen { ints_push(c.out, v) }
        }
    }
    let count = c.out.n - base
    c.us.caps.n = from
    if c.own != 0 { for j in irange(0, count) { if f.lo.own.d[c.out.d[base + j]] != c.own { ints_push(c.us.caps, c.out.d[base + j]) } } }
    f.ast.xt.d[n] = 0
    if count > 0 {
        f.ast.xt.d[n] = ints_push(f.ast.pool, count)
        for k in irange(0, count) { ints_push(f.ast.pool, c.out.d[base + k]) }
    }
    c.out.n = base
}

// The closure with value n becomes a `dyn fn`, which owns copies of what it uses: what it changes outside would be lost
fn closure_stored(mut f: Front, mut c: Check, n: int) {
    mut x = n
    if f.ast.k.d[x] == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL() { x = made_from(f, c, rnum(f.ast.rf.d[x])) }
    if x == 0 { return }
    if f.ast.k.d[x] != N_CLOSURE() { return }
    let q = f.ast.d.d[x]
    if q < c.lo0 { return }
    let ch = c.us.chnode.d[q - c.lo0]
    if ch == 0 { return }
    msg_stored_change(f, c, n, x, c.us.copyof.d[q - c.lo0], ch)
    c.us.chnode.d[q - c.lo0] = 0
}

// ---- closures in variables ---------------------------------------------------------------------------------------------
// let f = |x| x + 1: nothing says what x is, so the body waits for the first use of f. Record: variable, node, journal, depth
fn closure_waits(f: Front, v: int) -> bool {
    if f.ast.k.d[v] != N_CLOSURE() { return false }
    let ps = f.ast.a.d[v]
    for i in irange(0, list_len(f.ast, ps)) { if f.ast.b.d[list_at(f.ast, ps, i)] == 0 { return true } }
    return false
}

fn closure_later(mut f: Front, mut c: Check, p: int, n: int) {
    let q = local_new(f, c, 0, n, 0, 0, LK_CLOSURE())
    f.ast.d.d[n] = q
    let r = fresh(f, VC_ANY(), n)
    let t = closure_head(f, c, n, 0, r)
    typed(f, c, p, t)
    ints_push(c.pend, 0)
    ints_push(c.pend, n)
    ints_push(c.pend, c.jn.n)
    ints_push(c.pend, c.depth)
    let v = local_new(f, c, f.ast.a.d[p], p, t, f.ast.c.d[p], LK_WAITS())
    c.pend.d[c.pend.n - 4] = v
    local_show(f, c, v)
    f.ast.rf.d[p] = ref_make(RK_LOCAL(), v)
}

// The body of the closure in variable v is read now, with the names that were visible where it stands
fn closure_now(mut f: Front, mut c: Check, v: int) {
    mut i = c.pend.n - 4
    while i >= 0 && c.pend.d[i] != v { i -= 4 }
    f.lo.kind.d[v] = LK_VAR()
    if i < 0 { return }
    let n = c.pend.d[i + 1]
    let mark = c.pend.d[i + 2]
    let depth = c.depth
    let own = c.own
    let clo = c.clo
    c.depth = c.pend.d[i + 3]
    c.own = f.lo.own.d[v]
    c.clo = 0
    if c.own < 0 { c.clo = 0 - c.own }
    let top = c.jn.n
    mut j = top
    while j > mark { j -= 2 ; journal_swap(c, j) }
    let t = closure_read(f, c, n, f.ast.d.d[n], f.lo.ty.d[v])
    j = mark
    while j < top { journal_swap(c, j) ; j += 2 }
    c.depth = depth
    c.own = own
    c.clo = clo
    f.lo.ty.d[v] = t
}

fn journal_swap(mut c: Check, j: int) {
    let name = c.jn.d[j]
    let v = c.vis.d[name]
    c.vis.d[name] = c.jn.d[j + 1]
    c.jn.d[j + 1] = v
}

// f is used as a value of a function type: that tells the types of its parameters
fn closure_wanted(mut f: Front, mut c: Check, v: int, want: int) {
    if want != 0 {
        let w = want_inner(f, want)
        let t = f.lo.ty.d[v]
        if f.ty.kind.d[w] == K_FN() || f.ty.kind.d[w] == K_DFN() {
            let count = min2(tl_len(f.ty, f.ty.a.d[w]), tl_len(f.ty, f.ty.a.d[t]))
            for i in irange(0, count) { unify(f, tl_at(f.ty, f.ty.a.d[t], i), tl_at(f.ty, f.ty.a.d[w], i)) }
        }
    }
    closure_now(f, c, v)
}

// The first call f(1, 2) does the same with the types of its arguments
fn call_waiting(mut f: Front, mut c: Check, n: int, g: int, v: int) -> int {
    let t = f.lo.ty.d[v]
    refer(f, c, g, ref_make(RK_LOCAL(), v), t)
    if c.us.mp.watch != 0 { alive_use(f, c, g, v) }
    var_read(c, v)
    if f.lo.own.d[v] != c.own { ints_push(c.us.caps, v) }
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let ps = f.ty.a.d[t]
    if count != tl_len(f.ty, ps) {
        msg_value_count(f, c, n, t, count)
        // The next call may tell the types; when there is none, this message is enough
        args_any(f, c, n)
        vars_error(f, t)
        f.lo.kind.d[v] = LK_VAR()
        return typed(f, c, n, TY_ERR())
    }
    f.ast.rf.d[n] = RK_CALLVAL()
    for i in irange(0, count) {
        let a = list_at(f.ast, list, i)
        f.ast.rf.d[a] = ref_make(RK_FIELD(), i)
        let p = ty_head(f.ty, tl_at(f.ty, ps, i))
        if f.ty.kind.d[p] == K_MUT() { arg_to(f, c, f.ast.a.d[a], ty_head(f.ty, f.ty.a.d[p]), true, 0) } else { arg_to(f, c, f.ast.a.d[a], p, false, 0) }
    }
    closure_now(f, c, v)
    typed(f, c, g, f.lo.ty.d[v])
    return call_done(f, c, n, f.ty.b.d[ty_head(f.ty, f.lo.ty.d[v])])
}

// The scope of v ends and nobody has used it
fn closure_never(mut f: Front, mut c: Check, v: int) {
    f.lo.kind.d[v] = LK_VAR()
    let n = closure_of(c, v)
    let ps = f.ast.a.d[n]
    mut p = 0
    for i in irange(0, list_len(f.ast, ps)) { if p == 0 && f.ast.b.d[list_at(f.ast, ps, i)] == 0 { p = list_at(f.ast, ps, i) } }
    let x = err(f, 320, f.ast.at.d[p], f.ast.to.d[p])
    say(f, "nothing says which type ")
    say_source(f, f.ast.at.d[p], f.ast.to.d[p])
    say(f, " has: ")
    tell_name(f, f.lo.name.d[v])
    say(f, " is never called")
    why(f, x, f.ast.at.d[f.lo.node.d[v]])
    say(f, "the first call of a closure in a variable tells the types of its parameters")
    fix(f, x, f.ast.to.d[p], f.ast.to.d[p], 0)
    say(f, ": int")
    let t = f.lo.ty.d[v]
    vars_error(f, t)
}

fn closure_of(c: Check, v: int) -> int {
    mut i = c.pend.n - 4
    while i >= 0 { if c.pend.d[i] == v { return c.pend.d[i + 1] } ; i -= 4 }
    return 0
}

// Every unknown inside of a type becomes an error that was reported
fn vars_error(mut f: Front, ty: int) {
    let t = ty_head(f.ty, ty)
    if (f.ty.flags.d[t] & TF_VAR()) == 0 { return }
    let k = f.ty.kind.d[t]
    if k == K_VAR() { var_error(f.ty, t) ; return }
    if k == K_FN() || k == K_DFN() {
        for i in irange(0, tl_len(f.ty, f.ty.a.d[t])) { vars_error(f, tl_at(f.ty, f.ty.a.d[t], i)) }
        vars_error(f, f.ty.b.d[t])
        return
    }
    mut list = 0
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() { list = f.ty.b.d[t] }
    if k == K_TUPLE() || k == K_DIMS() { list = f.ty.a.d[t] }
    if list != 0 { for j in irange(0, tl_len(f.ty, list)) { vars_error(f, tl_at(f.ty, list, j)) } } else { vars_error(f, f.ty.a.d[t]) }
}

// ---- x? ------------------------------------------------------------------------------------------------------------------
fn ck_try(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let x = f.ast.a.d[n]
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    if t == TY_ERR() || t == TY_NEVER() { return typed(f, c, n, t) }
    if c.contract != 0 { msg_contract_leaves(f, c, n) }
    let round = par_round(c)
    if round != 0 { msg_leaves_par(f, c, n, round) ; if is_opt(f, t) || is_res(f, t) { return typed(f, c, n, nom_arg(f, t, 0)) } }
    if var_class(f, t) >= 0 {
        let known = var_settle(f, c, x, t, 0)
        if known == 0 { return msg_unknown_member(f, c, n, x, 0) }
        return try_plain(f, c, n, x, known)
    }
    if is_opt(f, t) { return try_option(f, c, n, x, nom_arg(f, t, 0)) }
    if is_res(f, t) { return try_result(f, c, n, x, nom_arg(f, t, 0), nom_arg(f, t, 1)) }
    return try_plain(f, c, n, x, t)
}

// The value cannot fail
fn try_plain(mut f: Front, mut c: Check, n: int, x: int, t: int) -> int {
    let d = err(f, 326, f.ast.to.d[x], f.ast.to.d[n])
    say(f, "this value cannot fail, `?` has nothing to do")
    why(f, d, f.ast.at.d[x])
    say(f, "its type is ")
    tell_ty(f, t)
    fix(f, d, f.ast.to.d[x], f.ast.to.d[n], 1)
    f.ast.ty.d[n] = t
    return t
}

fn try_option(mut f: Front, mut c: Check, n: int, x: int, inner: int) -> int {
    if c.ret == 0 {
        c.ret = nom1(f, LANG_OPTION(), fresh(f, VC_ANY(), n))
        c.retn = n
        return typed(f, c, n, inner)
    }
    let r = ty_head(f.ty, c.ret)
    if is_opt(f, r) || r == TY_ERR() { return typed(f, c, n, inner) }
    if var_class(f, r) == VC_ANY() { unify(f, r, nom1(f, LANG_OPTION(), fresh(f, VC_ANY(), n))) ; return typed(f, c, n, inner) }
    let d = err(f, 326, f.ast.to.d[x], f.ast.to.d[n])
    say(f, "`?` would return None here, and this function returns ")
    say_result(f, r)
    msg_ret_why(f, c, d)
    fix(f, d, f.ast.to.d[x], f.ast.to.d[n], 0)
    if is_res(f, r) {
        say(f, " ?? return Err(")
        put(f.dg.text, 34)
        say(f, "nothing found")
        put(f.dg.text, 34)
        say(f, ")")
    } else { say(f, " ?? return") }
    return typed(f, c, n, inner)
}

fn try_result(mut f: Front, mut c: Check, n: int, x: int, inner: int, e: int) -> int {
    if c.ret == 0 {
        c.ret = nom2(f, LANG_RESULT(), fresh(f, VC_ANY(), n), e)
        c.retn = n
        return typed(f, c, n, inner)
    }
    let r = ty_head(f.ty, c.ret)
    if r == TY_ERR() { return typed(f, c, n, inner) }
    if var_class(f, r) == VC_ANY() { unify(f, r, nom2(f, LANG_RESULT(), fresh(f, VC_ANY(), n), e)) ; return typed(f, c, n, inner) }
    if is_res(f, r) {
        let to = nom_arg(f, r, 1)
        if e != to && e != TY_ERR() && to != TY_ERR() { try_error(f, c, n, e, to) }
        return typed(f, c, n, inner)
    }
    let d = err(f, 326, f.ast.to.d[x], f.ast.to.d[n])
    if is_opt(f, r) {
        say(f, "`?` would return the error, and this function returns ")
        tell_ty(f, r)
        msg_ret_why(f, c, d)
        fix(f, d, f.ast.to.d[x], f.ast.to.d[n], 0)
        say(f, ".ok()?")
        return typed(f, c, n, inner)
    }
    say(f, "`?` passes the error on to the caller, but this function ")
    if r == TY_UNIT() { say(f, "returns no result") } else { say(f, "returns ") ; say_ty(f, r) }
    msg_ret_why(f, c, d)
    if c.clo == 0 && c.d > 0 {
        if f.de.kind.d[c.d] == D_FN() {
            let at = sig_end(f, c.d)
            fix(f, d, at, at, b2i(f.de.name.d[c.d] == NM_MAIN() && r == TY_UNIT()))
            say(f, " ! Error")
        }
    }
    return typed(f, c, n, inner)
}

// The error e leaves a function whose errors have the type `to`
fn try_error(mut f: Front, mut c: Check, n: int, e: int, to: int) {
    if unify(f, e, to) { return }
    let g = from_find(f, e, to, c.us.got)
    if g != 0 {
        f.ast.rf.d[n] = ref_make(RK_DECL(), g)
        f.ast.xt.d[n] = c.us.got.d[0]
        use_decl(f, c, g, n)
        if f.ast.xt.d[n] != 0 { ints_push(c.us.insts, n) }
        return
    }
    if is_nom(f, to, f.lang.d[LANG_ERROR()]) { return }
    let d = err(f, 326, f.ast.to.d[n] - 1, f.ast.to.d[n])
    say(f, "the error ")
    tell_ty(f, e)
    say(f, " does not become ")
    tell_a(f, to)
    say(f, " by itself")
    msg_ret_why(f, c, d)
    if f.ty.kind.d[to] != K_NOM() || c.d <= 0 { return }
    let en = f.ty.a.d[to]
    if pkg_of(f, en) == 1 { return }
    sig(f, en)
    if sql_storage(f, c, d, n, e, to, en) { return }
    // One finished impl for each variant that can hold the error
    if f.de.kind.d[en] == D_ENUM() {
        mut said = 0
        for v in irange(0, info(f, en, I_NFIELDS())) {
            let r = variant_rec(f, en, v)
            let many = f.de.pool.d[r + VI_NFIELDS()]
            mut part = 0
            if many == 1 { part = ty_head(f.ty, f.de.pool.d[f.de.pool.d[r + VI_FIELDS()] + FI_TYPE()]) }
            if said < 4 && (many == 0 || part == e || is_text(f, part)) {
                said += 1
                from_impl(f, c, d, e, to)
                say_name(f, f.de.pool.d[r + VI_NAME()])
                from_part(f, many, part == e)
            }
        }
        return
    }
    if f.de.kind.d[en] != D_STRUCT() || info(f, en, I_NFIELDS()) != 1 { return }
    let one = ty_head(f.ty, f.de.pool.d[info(f, en, I_FIELDS()) + FI_TYPE()])
    if one != e && !is_text(f, one) { return }
    from_impl(f, c, d, e, to)
    say_ty(f, to)
    from_part(f, 1, one == e)
}

fn from_impl(mut f: Front, c: Check, d: int, e: int, to: int) {
    let end = decl_end(f, c.d)
    fix(f, d, end, end, 0)
    put(f.dg.text, 10)
    put(f.dg.text, 10)
    say(f, "impl From<")
    say_ty(f, e)
    say(f, "> for ")
    say_ty(f, to)
    say(f, " { fn from(e: ")
    say_ty(f, e)
    say(f, ") -> ")
    say_ty(f, to)
    say(f, " { ")
}
fn from_part(mut f: Front, many: int, whole: bool) {
    if many == 1 {
        say(f, "(")
        if whole { say(f, "e") } else { say(f, "f") ; put(f.dg.text, 34) ; say(f, "{e}") ; put(f.dg.text, 34) }
        say(f, ")")
    }
    say(f, " } }")
}

// ---- tasks -----------------------------------------------------------------------------------------------------------------
// The body runs as something of its own: `return`, `?` and `break` do not leave it, outer variables do not change in it.
// ret0: the type of its results when that is known, or 0
fn own_body(mut f: Front, mut c: Check, x: int, ret0: int) -> int {
    let ret = c.ret
    let retn = c.retn
    let clo = c.clo
    let wall = c.us.wall
    c.ret = ret0
    c.retn = x
    c.clo = 0 - x
    c.us.wall = f.lo.name.n
    let open = reach_open(c)
    mut t = ret0
    if ret0 != 0 { check_to(f, c, x, ret0, WHY_CLOSURE(), x) } else {
        t = check_hint(f, c, x, 0)
        if c.ret != 0 {
            convert(f, c, x, t, c.ret, WHY_CLOSURE(), x)
            t = c.ret
        }
    }
    reach_back(c, open)
    c.fl.snap.n = open
    c.ret = ret
    c.retn = retn
    c.clo = clo
    c.us.wall = wall
    return ty_head(f.ty, t)
}

fn ck_attempt(mut f: Front, mut c: Check, n: int, want: int) -> int {
    if f.lang.d[LANG_RESULT()] == 0 || f.lang.d[LANG_ERROR()] == 0 { own_body(f, c, f.ast.a.d[n], 0) ; return typed(f, c, n, TY_ERR()) }
    // A block that never ends in a value gives ()
    let v = fresh(f, VC_ANY(), n)
    ints_push(f.ix.defs, v)
    ints_push(f.ix.defs, TY_UNIT())
    let t = nom2(f, LANG_RESULT(), v, ty_make(f.ty, K_NOM(), f.lang.d[LANG_ERROR()], 0))
    own_body(f, c, f.ast.a.d[n], t)
    return typed(f, c, n, t)
}

fn ck_spawn(mut f: Front, mut c: Check, n: int) -> int {
    serve_meant(f, c, f.ast.a.d[n])
    let t = own_body(f, c, f.ast.a.d[n], 0)
    if f.lang.d[LANG_TASK()] == 0 { return typed(f, c, n, TY_ERR()) }
    let r = nom1(f, LANG_TASK(), t)
    spawn_apart(f, c, n, r)
    return typed(f, c, n, r)
}

// `spawn f(a(x), b.c)` computes its arguments here, and only the call runs in the task (1.5): the node becomes
//   { let _a = a(x) ; let _b = b.c ; spawn f(_a, _b) }
// after everything has its type. So the task takes along values, and not the variables that they are made of
fn spawn_apart(mut f: Front, mut c: Check, n: int, ty: int) {
    let call = f.ast.a.d[n]
    if f.ast.k.d[call] != N_CALL() || f.dg.errors.n > 0 { return }
    let list = f.ast.b.d[call]
    let w = f.ix.stk.n
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        if f.ast.k.d[a] != N_ARG() { continue }
        let e = f.ast.a.d[a]
        let et = ty_head(f.ty, f.ast.ty.d[e])
        if stays_apart(f, e) || et <= TY_NEVER() || (f.ty.flags.d[et] & TF_VAR()) != 0 || f.ty.kind.d[et] == K_MUT() { continue }
        let at = f.ast.at.d[e]
        let to = f.ast.to.d[e]
        // It stands in front of the call: what lies between the ends of the call counts as the task's own
        let p = node4(f.ast, P_BIND(), f.ast.at.d[n], f.ast.at.d[n], 0, 0, 0, 0)
        let v = local_new(f, c, 0, p, et, 0, LK_VAR())
        c.us.read.d[v - c.lo0] = 1
        f.ast.rf.d[p] = ref_make(RK_LOCAL(), v)
        f.ast.ty.d[p] = et
        let y = node3(f.ast, N_NAME(), at, to, 0, 0, 0)
        f.ast.rf.d[y] = ref_make(RK_LOCAL(), v)
        f.ast.ty.d[y] = et
        f.ast.cv.d[y] = f.ast.cv.d[e]
        f.ast.cv.d[e] = 0
        f.ast.a.d[a] = y
        ints_push(f.ix.stk, node4(f.ast, N_LET(), at, to, p, 0, e, 0))
    }
    if f.ix.stk.n == w { return }
    let m = node3(f.ast, N_SPAWN(), f.ast.at.d[n], f.ast.to.d[n], call, 0, 0)
    f.ast.ty.d[m] = ty
    let lets = list_of(f.ast, f.ix.stk, w)
    f.ast.k.d[n] = N_BLOCK()
    f.ast.a.d[n] = lets
    f.ast.b.d[n] = m
}
// Names, constants and closures are what they are in the task as well, and `?` and `return` belong to it
fn stays_apart(mut f: Front, e: int) -> bool {
    let k = f.ast.k.d[e]
    if k == N_NAME() || k == N_CLOSURE() || k == N_MUT() || k == N_INT() || k == N_FLOAT() || k == N_STR() || k == N_BOOL() || k == N_CHAR() || k == N_NONE() { return true }
    let w = f.ix.stk.n
    ints_push(f.ix.stk, e)
    mut leaves = false
    while f.ix.stk.n > w && !leaves {
        let x = ints_pop(f.ix.stk)
        let kx = f.ast.k.d[x]
        if kx == N_TRY() || kx == N_RETURN() || kx == N_SPAWN() || kx == N_ATTEMPT() { leaves = true } else if kx != N_CLOSURE() { kids(f.ast, f.ix.stk, x) }
    }
    f.ix.stk.n = w
    return leaves
}

// scope { ... }, scope(timeout: d) { ... }
fn ck_scope(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let wk = c.wk
    let wa = c.wa
    let args = f.ast.b.d[n]
    for i in irange(0, list_len(f.ast, args)) { check_hint(f, c, f.ast.a.d[list_at(f.ast, args, i)], 0) }
    c.wk = wk
    c.wa = wa
    return ck_inner_block(f, c, n, want)
}

// ---- values in brackets --------------------------------------------------------------------------------------------------------
fn ck_none(mut f: Front, mut c: Check, n: int, want: int) -> int {
    if want != 0 {
        mut w = ty_head(f.ty, want)
        for i in irange(0, 8) {
            if is_opt(f, w) { return typed(f, c, n, w) }
            if is_res(f, w) { w = nom_arg(f, w, 0) }
        }
        // Where a Json is wanted None is null: an option of anything becomes one
        if is_json(f, w) && f.lang.d[LANG_OPTION()] != 0 { return typed(f, c, n, nom1(f, LANG_OPTION(), TY_BOOL())) }
    }
    if f.lang.d[LANG_OPTION()] == 0 { return typed(f, c, n, TY_ERR()) }
    return typed(f, c, n, nom1(f, LANG_OPTION(), fresh(f, VC_ANY(), n)))
}

// One part of a value; wk != 0: the type is required
fn item_to(mut f: Front, mut c: Check, x: int, want: int, wk: int, wa: int) -> int {
    empty_map(f, x)
    if want == 0 { return check_hint(f, c, x, 0) }
    if wk == 0 { return check_hint(f, c, x, want) }
    let t = check_to(f, c, x, want, wk, wa)
    if t == TY_ERR() || t == TY_NEVER() { return want }
    return t
}

fn ck_tuple(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let wk = c.wk
    let wa = c.wa
    let list = f.ast.a.d[n]
    let count = list_len(f.ast, list)
    mut ws = 0
    if want != 0 {
        let w = want_inner(f, want)
        if f.ty.kind.d[w] == K_TUPLE() { if tl_len(f.ty, f.ty.a.d[w]) == count { ws = f.ty.a.d[w] } }
    }
    let base = f.ix.stk.n
    for i in irange(0, count) {
        mut wi = 0
        if ws != 0 { wi = tl_at(f.ty, ws, i) }
        let t = item_to(f, c, list_at(f.ast, list, i), wi, wk, wa)
        ints_push(f.ix.stk, t)
    }
    return typed(f, c, n, ty_make(f.ty, K_TUPLE(), stk_list(f, base), 0))
}

// The element type a wanted type asks for, 0 = none
fn elem_wanted(mut f: Front, want: int) -> int {
    if want == 0 { return 0 }
    return elem_of(f, want_inner(f, want))
}

// Is x a run written with brackets?
fn is_rows(f: Front, x: int) -> bool { return f.ast.k.d[x] == N_ARRAY() || f.ast.k.d[x] == N_REPEAT() }

// `mut rows = [[], []]`: rows whose length is not the same constant for all are lists, others stay arrays inside of the list
fn grow_rows(mut f: Front, t: int) -> int {
    let h = ty_head(f.ty, t)
    let k = f.ty.kind.d[h]
    if k != K_RUN() && k != K_ARR() { return t }
    if k == K_ARR() { if f.ty.b.d[h] != ty_num(f.ty, 0) { return t } }
    return nom1(f, LANG_LIST(), f.ty.a.d[h])
}

fn ck_array(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let wk = c.wk
    let wa = c.wa
    let grow = c.us.grow == n
    c.us.grow = 0
    let list = f.ast.a.d[n]
    let count = list_len(f.ast, list)
    mut e = elem_wanted(f, want)
    // [1, "a"] where a Json is wanted
    if want != 0 { if is_json(f, want_inner(f, want)) { e = want_inner(f, want) } }
    if count == 0 {
        mut e0 = e
        if e == 0 { e0 = fresh(f, VC_ANY(), n) }
        return typed(f, c, n, ty_make(f.ty, K_ARR(), e0, ty_num(f.ty, 0)))
    }
    mut common = TY_NEVER()
    if e != 0 && wk != 0 {
        for i in irange(0, count) { item_to(f, c, list_at(f.ast, list, i), e, wk, wa) }
        common = e
    } else {
        let base = c.work.n
        mut rows = false
        for j in irange(0, count) {
            let x = list_at(f.ast, list, j)
            mut hint = e
            if hint == 0 && common > TY_NEVER() { hint = common }
            empty_map(f, x)
            if grow && is_rows(f, x) { c.us.grow = x ; rows = true }
            let t = check_hint(f, c, x, hint)
            ints_push(c.work, x)
            ints_push(c.work, t)
            if t == TY_ERR() || common == TY_ERR() { common = TY_ERR() } else {
                let k = common_type(f, common, t)
                if k == 0 { msg_elements(f, c, n, base) ; common = TY_ERR() } else { common = k }
            }
        }
        if rows { common = grow_rows(f, common) }
        arms_convert(f, c, base, common)
        c.work.n = base
    }
    return typed(f, c, n, ty_make(f.ty, K_ARR(), ty_head(f.ty, common), ty_num(f.ty, count)))
}

// [x; n]
fn ck_repeat(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let wk = c.wk
    let wa = c.wa
    let grow = c.us.grow == n && is_rows(f, f.ast.a.d[n])
    c.us.grow = 0
    if grow { c.us.grow = f.ast.a.d[n] }
    let e = elem_wanted(f, want)
    mut t = item_to(f, c, f.ast.a.d[n], e, wk, wa)
    if grow { t = convert(f, c, f.ast.a.d[n], t, grow_rows(f, t), WHY_OTHER(), n) }
    let x = f.ast.b.d[n]
    if t == TY_UNIT() || t == TY_NEVER() { note_unit(f, c, n, f.ast.a.d[n]) }
    let size = length_known(f, c, x)
    if size != 0 {
        // The lowering reads the count too: every part of it has its type
        check_to(f, c, x, TY_INT(), WHY_COUNT(), n)
        typed(f, c, x, TY_INT())
        return typed(f, c, n, ty_make(f.ty, K_ARR(), ty_head(f.ty, t), size))
    }
    check_to(f, c, x, TY_INT(), WHY_COUNT(), n)
    return typed(f, c, n, ty_run(f.ty, ty_head(f.ty, t)))
}

// A length that is known while compiling: K_NUM or K_PAR, 0 = it is not
fn length_known(mut f: Front, mut c: Check, x: int) -> int {
    if !const_shape(f, c, x, 0) { return 0 }
    let mark = diags_mark(f)
    let t = length_node(f, x, c.d)
    diags_drop(f, mark)
    if t == TY_ERR() || f.ty.kind.d[t] == K_VAR() { return 0 }
    // A size of a tensor is known at run time only
    if f.ty.kind.d[t] == K_PAR() { if (par_uses(f, t) & PU_CONST()) == 0 { return 0 } }
    return t
}

// Numbers, constants and generic parameters, joined by operators
fn const_shape(mut f: Front, mut c: Check, x: int, depth: int) -> bool {
    let k = f.ast.k.d[x]
    if k == N_INT() { return true }
    if k == N_NAME() {
        let name = f.ast.a.d[x]
        if c.vis.d[name] != 0 { return false }
        if c.d > 0 { if generic_find(f, c.d, name) != 0 { return true } }
        return is_capital(f, name)
    }
    if k == N_FIELD() { return path_of(f, c, f.ast.a.d[x]) > 0 && is_capital(f, f.ast.b.d[x]) }
    if k == N_BIN() && depth < 20 && f.ast.a.d[x] <= OP_SHR() { return const_shape(f, c, f.ast.b.d[x], depth + 1) && const_shape(f, c, f.ast.c.d[x], depth + 1) }
    return false
}

// ---- f"..." ------------------------------------------------------------------------------------------------------------------------
fn ck_ftext(mut f: Front, mut c: Check, n: int) -> int {
    let list = f.ast.a.d[n]
    for i in irange(0, list_len(f.ast, list)) {
        let p = list_at(f.ast, list, i)
        if f.ast.k.d[p] == N_FMT() { ftext_value(f, c, p) } else { f.ast.ty.d[p] = TY_STR() }
    }
    return typed(f, c, n, TY_STR())
}

fn ftext_value(mut f: Front, mut c: Check, p: int) {
    let x = f.ast.a.d[p]
    let r = f.ast.b.d[p]
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    typed(f, c, p, t)
    if r != 0 { ftext_format(f, c, p, x, r, t) }
    let h = ty_head(f.ty, seen_type(f, x))
    if h <= TY_STR() || (f.ty.kind.d[h] == K_VAR() && var_class(f, h) != VC_ANY()) { return }
    if r == 0 && part_of_run(f, h) == TY_U8() && !is_text(f, h) { note_bytes(f, c, x, h) }
    let show = f.lang.d[LANG_SHOW()]
    if show == 0 { return }
    bound_test(f, c, x, h, ty_make(f.ty, K_TRAIT(), show, 0))
    let g = member_find(f, show, c.nm.d[CN_SHOW()])
    if g != 0 { ints_push(c.us.hid, g) ; ints_push(c.us.hid, tl_one(f.ty, h)) ; ints_push(c.us.hid, f.ast.at.d[x]) }
}

fn ftext_format(mut f: Front, mut c: Check, p: int, x: int, r: int, t: int) {
    let width = f.ast.pool.d[r + F_WIDTH()]
    let digits = f.ast.pool.d[r + F_PREC()]
    let kind = f.ast.pool.d[r + F_KIND()]
    if width != 0 { check_to(f, c, width, TY_INT(), WHY_COUNT(), p) }
    if digits != 0 { check_to(f, c, digits, TY_INT(), WHY_COUNT(), p) }
    if t == TY_ERR() || t == TY_NEVER() || f.ty.kind.d[t] == K_PAR() { return }
    let whole = is_int_ty(t) || var_class(f, t) == VC_INT()
    let real = is_float_ty(t) || var_class(f, t) == VC_FLOAT()
    if digits != 0 || kind == 101 {
        // {n:.2} of an integer: the integer becomes a float by itself
        if whole { convert(f, c, x, t, TY_F64(), WHY_FORMAT(), p) ; return }
        if !real && f.ty.kind.d[t] != K_SIMD() && !is_opt(f, t) && f.ty.kind.d[t] != K_NOM() && elem_of(f, t) == 0 { msg_format(f, c, p, x, t, "digits after the point are for numbers") }
        return
    }
    if (kind == 120 || kind == 88 || kind == 98 || kind == 111) && !whole && t != TY_CHAR() && elem_of(f, t) == 0 { msg_format(f, c, p, x, t, "hexadecimal, octal and binary digits are for integers") }
}

// ---- ?name -------------------------------------------------------------------------------------------------------------------------------
// A hole: `check` tells what fits there
fn ck_hole(mut f: Front, mut c: Check, n: int, want: int) -> int {
    mut t = 0
    if want != 0 { t = ty_head(f.ty, want) } else { t = fresh(f, VC_ANY(), n) }
    msg_hole(f, c, n, t, want)
    f.ast.ty.d[n] = t
    if want == 0 { var_error(f.ty, t) ; return TY_ERR() }
    return t
}
