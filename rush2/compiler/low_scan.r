// Facts about a body, found in one walk over its tree before it is lowered for the first time:
//   - the variables that a loop or a closure may assign: they get phis at the header of the loop
//   - how big it is (small functions are expanded)
//   - which expressions change something: values read before them have to be kept
//   - the numbers of its variables, those of each closure counted on their own

struct Facts {
    done: Ints, nloc: Ints, size: Ints, // by declaration: 1 = scanned; its variables without those of its closures; nodes
    nclo: Ints, slot: Ints,             // by local: variables of the closure with this number; number of a variable at its owner
    fact: Ints,                         // by node: 1 = something in it changes a variable, 2 = it calls something, + 4 * place in pool of the
                                        // list of assigned variables
    pool: Ints,
    olds: Ints, oldat: Ints, body: int, // asserts and invariants with `old` in them: declaration, node; where those of a declaration begin, + 1; the declaration that is scanned
    w: Ints, asg: Ints,                 // scratch: nodes to visit, assigned variables
    known: Ints, nknown: int,           // by local: when it was declared in this walk, 0 = outside
    seen: Ints, stamp: int, count: int,
    inner: Ints,                        // by declaration: 1 = it may give a place inside of a `mut` parameter itself, 2 = it does not
    addr: Ints                          // by local: 1 = its address is taken (Ptr.of), so it lies in memory
}

fn facts_new() -> Facts {
    mut a = Facts { done: ints_new(256), nloc: ints_new(256), size: ints_new(256), nclo: ints_new(256), slot: ints_new(256), fact: ints_new(4096),
                    pool: ints_new(256), olds: ints_new(16), oldat: ints_new(16), body: 0, w: ints_new(256), asg: ints_new(64), known: ints_new(256), nknown: 0, seen: ints_new(256), stamp: 0, count: 0, addr: ints_new(256), inner: ints_new(256) }
    ints_push(a.pool, 0)
    return a
}

fn changes_runs(g: Low, n: int) -> bool { return n < g.s.fa.fact.n && (g.s.fa.fact.d[n] & 1) == 1 }
fn has_call(g: Low, n: int) -> bool { return n < g.s.fa.fact.n && (g.s.fa.fact.d[n] & 2) == 2 }
fn assigned_list(g: Low, n: int) -> int { if n < g.s.fa.fact.n { return g.s.fa.fact.d[n] >> 2 } ; return 0 }

// ---- the walk ---------------------------------------------------------------------------------------------------------
fn scan_need(mut f: Front, mut g: Low, d: int) {
    upto(g.s.fa.done, d + 1)
    if g.s.fa.done.d[d] == 1 { return }
    // Routines of types belong to no declaration
    if d != 0 { body_need(f, g, d) }
    upto(g.s.fa.nloc, f.de.kind.n)
    upto(g.s.fa.size, f.de.kind.n)
    upto(g.s.fa.nclo, f.lo.name.n)
    upto(g.s.fa.slot, f.lo.name.n)
    upto(g.s.fa.known, f.lo.name.n)
    upto(g.s.fa.seen, f.lo.name.n)
    upto(g.s.fa.addr, f.lo.name.n)
    upto(g.s.fa.fact, f.ast.k.n)
    g.s.fa.done.d[d] = 1
    if d == 0 { return }
    let lo = info(f, d, I_LOCALS())
    for i in irange(lo, lo + info(f, d, I_NLOCALS())) {
        let own = f.lo.own.d[i]
        if own < 0 {
            g.s.fa.slot.d[i] = g.s.fa.nclo.d[0 - own]
            g.s.fa.nclo.d[0 - own] += 1
        } else {
            g.s.fa.slot.d[i] = g.s.fa.nloc.d[d]
            g.s.fa.nloc.d[d] += 1
        }
    }
    let w = g.s.fa.w.n
    g.s.fa.body = d
    decl_kids(f, g.s.fa.w, d)
    let to = g.s.fa.w.n
    g.s.fa.count = 0
    for i in irange(w, to) { scan_node(f, g, g.s.fa.w.d[i], 0) }
    g.s.fa.w.n = w
    g.s.fa.asg.n = 0
    g.s.fa.size.d[d] = g.s.fa.count
}

// The expressions that belong to a declaration: body, defaults, clauses
fn decl_kids(f: Front, mut w: Ints, d: int) {
    let n = f.de.node.d[d]
    if n == 0 { return }
    let k = f.de.kind.d[d]
    if k == D_STRUCT() {
        let list = dec(f.ast, n, R_FIELDS())
        for i in irange(0, list_len(f.ast, list)) { kid(w, f.ast.c.d[list_at(f.ast, list, i)]) }
    }
    if k == D_ENUM() {
        for v in irange(0, info(f, d, I_NFIELDS())) {
            let r = variant_rec(f, d, v)
            for x in irange(0, f.de.pool.d[r + VI_NFIELDS()]) { kid(w, f.de.pool.d[f.de.pool.d[r + VI_FIELDS()] + x * FI_SIZE() + FI_DEFAULT()]) }
        }
    }
    if k == D_FN() || k == D_CONST() || k == D_STATIC() || k == D_TEST() || k == D_BENCH() { kid(w, dec(f.ast, n, R_BODY())) }
    if k == D_FN() || k == D_TEST() {
        let ps = dec(f.ast, n, R_PARAMS())
        for j in irange(0, list_len(f.ast, ps)) { kid(w, f.ast.c.d[list_at(f.ast, ps, j)]) }
    }
    if k == D_FN() || k == D_STRUCT() {
        let cs = dec(f.ast, n, R_CLAUSES())
        for m in irange(0, list_len(f.ast, cs)) {
            let c = list_at(f.ast, cs, m)
            if f.ast.a.d[c] == CL_REQUIRES() || f.ast.a.d[c] == CL_ENSURES() || f.ast.a.d[c] == CL_INVARIANT() { kid(w, f.ast.c.d[c]) }
        }
    }
}

// The answer: 1 = something in n changes a variable, + 2 = something is called
fn scan_node(mut f: Front, mut g: Low, n: int, enclosing: int) -> int {
    let k = f.ast.k.d[n]
    g.s.fa.count += 1
    if k <= N_UNIT() || k == N_NAME() { return 0 }
    if k == N_ASSERT() || k == N_FOR() || k == N_WHILE() || k == N_LOOP() { olds_note(f, g, n, k) }
    let round = k == N_FOR() || k == N_WHILE() || k == N_LOOP() || k == N_CLOSURE()
    let closure = if k == N_CLOSURE() { f.ast.d.d[n] } else { enclosing }
    let from = g.s.fa.asg.n
    let outside = g.s.fa.nknown
    let w = g.s.fa.w.n
    kids(f.ast, g.s.fa.w, n)
    let to = g.s.fa.w.n
    mut fl = 0
    for i in irange(w, to) { fl = bor(fl, scan_node(f, g, g.s.fa.w.d[i], closure)) }
    g.s.fa.w.n = w
    fl = bor(fl, scan_change(f, g, n, k, closure))
    if round { scan_set(g, n, from, outside) }
    if fl != 0 { g.s.fa.fact.d[n] = bor(g.s.fa.fact.d[n], fl) }
    return fl
}

fn scan_change(mut f: Front, mut g: Low, n: int, k: int, closure: int) -> int {
    if k == P_BIND() || k == P_RUN() {
        if rk(f.ast.rf.d[n]) == RK_LOCAL() { scan_known(g, rnum(f.ast.rf.d[n])) }
        return 0
    }
    if k == N_ASSIGN() {
        scan_place(f, g, f.ast.a.d[n], closure)
        return 1
    }
    if k == N_MUT() {
        scan_place(f, g, f.ast.a.d[n], closure)
        return 1
    }
    if k == N_CALL() || k == N_INDEX() {
        let rf = f.ast.rf.d[n]
        if rk(rf) == RK_CALLVAL() { return 3 }
        // p.set(f, x) of a Partial changes the variable p
        if k == N_CALL() && rk(rf) == RK_BUILTIN() && rnum(rf) == MQ_SET() {
            scan_place(f, g, f.ast.a.d[callee(f, n)], closure)
            return 1
        }
        if rk(rf) == RK_METHOD() || rk(rf) == RK_DECL() {
            if k == N_CALL() && f.de.kind.d[rnum(rf)] == D_FN() { if builtin_no(f, rnum(rf)) == B_PTR_OF() { scan_addr(f, g, list_at(f.ast, f.ast.b.d[n], 0)) } }
            scan_given(f, g, n, k, rnum(rf))
        }
        if rk(rf) == RK_METHOD() {
            if self_mut(f, rnum(rf)) {
                scan_place(f, g, if k == N_CALL() { f.ast.a.d[callee(f, n)] } else { f.ast.a.d[n] }, closure)
                return 3
            }
            return 2
        }
        return if rk(rf) == RK_DECL() { 2 } else { 0 }
    }
    return if k == N_SPAWN() || k == N_TLET() { 3 } else { 0 }
}

// Ptr.of(mut x), Ptr.of(mut x.f): the variable x
fn scan_addr(mut f: Front, mut g: Low, n: int) {
    let from = g.s.fa.asg.n
    scan_place(f, g, n, 0)
    for i in irange(from, g.s.fa.asg.n) { g.s.fa.addr.d[g.s.fa.asg.d[i]] = 1 }
    g.s.fa.asg.n = from
}
fn arg_expr(f: Front, n: int) -> int { return if f.ast.k.d[n] == N_ARG() { f.ast.a.d[n] } else { n } }

// A call that may give a place inside of its receiver or of a `mut` argument: that variable lies in memory
fn scan_given(mut f: Front, mut g: Low, n: int, k: int, d: int) {
    if f.de.kind.d[d] != D_FN() { return }
    if !gives_inner(f, g, d) { return }
    if rk(f.ast.rf.d[n]) == RK_METHOD() { scan_addr(f, g, if k == N_CALL() { f.ast.a.d[callee(f, n)] } else { f.ast.a.d[n] }) }
    if k == N_CALL() {
        let list = f.ast.b.d[n]
        for i in irange(0, list_len(f.ast, list)) { let x = arg_expr(f, list_at(f.ast, list, i)) ; if f.ast.k.d[x] == N_MUT() { scan_addr(f, g, x) } }
    }
}

// May function d give a place that is a part of a `mut` parameter itself, `mut self.x`, and not of memory behind an address, `mut self.xs[i]`?
fn gives_inner(mut f: Front, mut g: Low, d: int) -> bool {
    upto(g.s.fa.inner, f.de.kind.n)
    if g.s.fa.inner.d[d] != 0 { return g.s.fa.inner.d[d] == 1 }
    sig(f, d)
    // A function that calls itself is asked again before the answer is there
    g.s.fa.inner.d[d] = 1
    mut inner = lends(f, g, info(f, d, I_RESULT()))
    if inner {
        inner = false
        for i in irange(0, info(f, d, I_NPAR())) { if param_mut(f, d, i) { inner = true } }
    }
    if inner && builtin_no(f, d) != 0 { inner = false }
    let body = if inner { dec(f.ast, f.de.node.d[d], R_BODY()) } else { 0 }
    if inner && body != 0 {
        body_need(f, g, d)
        let w = g.s.fa.w.n
        ints_push(g.s.fa.w, body)
        mut at = w
        inner = false
        while at < g.s.fa.w.n && !inner {
            let x = g.s.fa.w.d[at]
            at += 1
            let k = f.ast.k.d[x]
            if k == N_MUT() || k == N_CALL() || k == N_INDEX() { inner = inner_root(f, g, x) }
            if k > N_UNIT() { kids(f.ast, g.s.fa.w, x) }
        }
        g.s.fa.w.n = w
    }
    g.s.fa.inner.d[d] = if inner { 1 } else { 2 }
    return inner
}

// Does the place n lie in a variable, without an address on the way there?
fn inner_root(mut f: Front, mut g: Low, n: int) -> bool {
    mut x = n
    mut steps = 0
    while steps < 1000 {
        steps += 1
        let k = f.ast.k.d[x]
        let rf = f.ast.rf.d[x]
        if k == N_NAME() { return rk(rf) == RK_LOCAL() && x != n }
        if k == N_MUT() || k == N_FIELD() || k == N_TUPAT() { x = f.ast.a.d[x] }
        else if k == N_INDEX() && rk(rf) != RK_METHOD() {
            if f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[f.ast.a.d[x]])] != K_ARR() { return false }
            x = f.ast.a.d[x]
        } else if (k == N_CALL() || k == N_INDEX()) && rk(rf) == RK_METHOD() {
            if f.de.kind.d[rnum(rf)] != D_FN() { return false }
            if !gives_inner(f, g, rnum(rf)) { return false }
            x = if k == N_CALL() { f.ast.a.d[callee(f, x)] } else { f.ast.a.d[x] }
        } else if k == N_CALL() && rk(rf) == RK_DECL() {
            if f.de.kind.d[rnum(rf)] != D_FN() { return false }
            return gives_inner(f, g, rnum(rf))
        } else { return false }
    }
    return true
}
fn has_addr(g: Low, v: int) -> bool { return v < g.s.fa.addr.n && g.s.fa.addr.d[v] == 1 }

fn scan_known(mut g: Low, v: int) {
    if g.s.fa.known.d[v] != 0 { return }
    g.s.fa.nknown += 1
    g.s.fa.known.d[v] = g.s.fa.nknown
}

fn self_mut(mut f: Front, d: int) -> bool {
    sig(f, d)
    if info(f, d, I_NPAR()) == 0 { return false }
    return param_mut(f, d, 0)
}

// An element store keeps the descriptor intact, so it needs no loop phi.
// For a closure it still writes to the captured variable. Taking a snapshot
// as for a read-only capture would send those writes to a private copy.
fn scan_place(mut f: Front, mut g: Low, n: int, closure: int) {
    mut x = n
    mut more = true
    while more {
        let k = f.ast.k.d[x]
        if k == N_NAME() {
            if rk(f.ast.rf.d[x]) == RK_LOCAL() { ints_push(g.s.fa.asg, rnum(f.ast.rf.d[x])) }
            more = false
        } else if k == N_FIELD() || k == N_TUPAT() || k == N_MUT() || k == N_ARG() { x = f.ast.a.d[x] }
        else if k == N_INDEX() && f.ast.rf.d[x] != 0 { x = f.ast.a.d[x] }
        else if k == N_INDEX() && closure != 0 {
            let v = root_local(f, x)
            if v > 0 && v < closure { ints_push(g.s.fa.asg, v) }
            more = false
        }
        else if k == N_TUPLE() {
            let list = f.ast.a.d[x]
            for i in irange(0, list_len(f.ast, list)) { scan_place(f, g, list_at(f.ast, list, i), closure) }
            more = false
        } else { more = false }
    }
}

// Stores the variables asg[from..] that were declared outside of node n; they stay on the stack for what is around it
fn scan_set(mut g: Low, n: int, from: int, outside: int) {
    g.s.fa.stamp += 1
    mut m = from
    for i in irange(from, g.s.fa.asg.n) {
        let v = g.s.fa.asg.d[i]
        if g.s.fa.seen.d[v] != g.s.fa.stamp && g.s.fa.known.d[v] <= outside {
            g.s.fa.seen.d[v] = g.s.fa.stamp
            g.s.fa.asg.d[m] = v
            m += 1
        }
    }
    g.s.fa.asg.n = m
    if m == from { return }
    let at = ints_push(g.s.fa.pool, m - from)
    for j in irange(from, m) { ints_push(g.s.fa.pool, g.s.fa.asg.d[j]) }
    g.s.fa.fact.d[n] = bor(g.s.fa.fact.d[n] & 3, at << 2)
}
