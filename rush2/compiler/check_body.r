// The bodies: which expressions a declaration has, with which names and which wanted types, and in which order bodies are read.
//
// check_program(f) reads everything outside of the library and whatever it uses. check_body(f, c, d) reads one declaration and leaves its
// tree finished: no unknown types, all conversions, all references. A body is read once, generic ones with their parameters as opaque types.
// Local names of d: I_LOCALS and I_NLOCALS, parameters first, in their order.

// ---- one declaration --------------------------------------------------------------------------------------------------------
fn check_body(mut f: Front, mut c: Check, d: int) {
    if d <= 0 { return }
    if f.de.state.d[d] >= 3 { return }
    sig(f, d)
    let k = f.de.kind.d[d]
    if k == D_USE() || k == D_ALIAS() || k == D_IMPL() { f.de.state.d[d] = 4 ; return }
    f.de.state.d[d] = 3
    body_open(f, c, d)
    if k == D_FN() { body_fn(f, c, d) }
    if k == D_CONST() || k == D_STATIC() { body_const(f, c, d, k) }
    if k == D_TEST() || k == D_BENCH() { body_test(f, c, d) }
    if k == D_STRUCT() { body_struct(f, c, d) }
    if k == D_ENUM() { for i in irange(0, info(f, d, I_NFIELDS())) { body_defaults(f, c, f.de.pool.d[variant_rec(f, d, i) + VI_FIELDS()], f.de.pool.d[variant_rec(f, d, i) + VI_NFIELDS()]) } }
    body_close(f, c, d)
    f.de.state.d[d] = 4
}

// A length n in the types of declaration d that has to be computed (consts_len.r)
fn check_length(mut f: Front, mut c: Check, d: int, n: int) {
    body_open(f, c, d)
    let mark = scope_in(c)
    check_to(f, c, n, TY_INT(), WHY_TYPE(), n)
    scope_out(f, c, mark)
    body_close(f, c, d)
    check_used(f, c)
}

fn body_open(mut f: Front, mut c: Check, d: int) {
    c.d = d
    c.module = f.de.mod.d[d]
    c.selfty = 0
    let k = f.de.kind.d[d]
    if f.de.own.d[d] != 0 || k == D_STRUCT() || k == D_ENUM() { c.selfty = self_type(f, d) }
    c.ret = 0
    c.retn = 0
    c.own = 0
    c.clo = 0
    c.depth = 0
    c.nest = 0
    c.wk = 0
    c.wa = 0
    c.lo0 = f.lo.name.n
    c.var0 = f.ty.vto.n
    c.patmu = 0
    c.loopnow = 0
    c.unused = 0
    c.contract = CT_NONE()
    c.jn.n = 0
    c.late.n = 0
    c.wait.n = 0
    c.consts.n = 0
    c.loops.n = 0
    c.pend.n = 0
    c.work.n = 0
    c.out.n = 0
    c.fl.una.n = 0
    c.fl.snap.n = 0
    c.fl.dead = 0
    c.us.read.n = 0
    c.us.before.n = 0
    c.us.change.n = 0
    c.us.chnode.n = 0
    c.us.copyof.n = 0
    c.us.capof.n = 0
    c.us.value.n = 0
    c.us.num.n = 0
    c.us.asint.n = 0
    c.us.mp.filled.n = 0
    c.us.mp.added.n = 0
    c.us.mp.adding = 0
    c.us.mp.recv = 0
    c.us.mp.refs.n = 0
    c.us.mp.moves.n = 0
    c.us.mp.watch = 0
    c.us.starts.n = 0
    c.us.brk.n = 0
    c.us.block = 0
    c.us.early = 0
    c.us.log.n = 0
    c.us.seq = 0
    c.us.caps.n = 0
    c.us.insts.n = 0
    c.us.wall = 0
    c.us.meta = 0
    c.us.cell = 0
    c.us.defs0 = f.ix.defs.n
    f.ix.env = d
    f.ix.at = decl_at(f, d)
    f.ix.guard = 0
    if c.vis.n < f.nm.start.n { ck_room(f, c) }
    info_set(f, d, I_LOCALS(), c.lo0)
}

fn body_close(mut f: Front, mut c: Check, d: int) {
    scope_out(f, c, 0)
    finish_types(f, c)
    info_set(f, d, I_NLOCALS(), f.lo.name.n - c.lo0)
}

// ---- functions ----------------------------------------------------------------------------------------------------------------
fn body_fn(mut f: Front, mut c: Check, d: int) {
    let n = f.de.node.d[d]
    let ps = dec(f.ast, n, R_PARAMS())
    let count = list_len(f.ast, ps)
    let types = info(f, d, I_PARAMS())
    body_params(f, c, ps, types, count)
    let r = info(f, d, I_RESULT())
    c.ret = r
    c.retn = dec(f.ast, n, R_RESULT())
    for i in irange(0, count) {
        let p = list_at(f.ast, ps, i)
        let x = f.ast.c.d[p]
        // A shared declaration has one expression and one type annotation.
        // A second pass over that AST would insert its conversions twice.
        if x != 0 && i > 0 && x == f.ast.c.d[list_at(f.ast, ps, i - 1)] { continue }
        if x != 0 { check_to(f, c, x, tl_at(f.ty, types, i), WHY_DEFAULT(), p) }
    }
    let mark = scope_in(c)
    for j in irange(0, count) { if f.lo.name.d[c.lo0 + j] != 0 { local_show(f, c, c.lo0 + j) } }
    body_clauses(f, c, dec(f.ast, n, R_CLAUSES()), r)
    let body = dec(f.ast, n, R_BODY())
    if body != 0 {
        c.fl.dead = 0
        if dec_has(f.ast, n, RF_SCRIPT()) { body_script(f, c, d, body) } else { body_to(f, c, body, r) }
    }
    scope_out(f, c, mark)
}

// The body of a function whose result has type r
fn body_to(mut f: Front, mut c: Check, body: int, r: int) {
    c.wk = WHY_RESULT()
    c.wa = c.retn
    if f.ast.k.d[body] == N_BLOCK() { convert(f, c, body, check_expr(f, c, body, r), r, WHY_RESULT(), c.retn) } else { block_tail(f, c, body, r, WHY_RESULT(), c.retn) }
}

// Parameters are the first locals, in their order
fn body_params(mut f: Front, mut c: Check, ps: int, types: int, count: int) {
    for i in irange(0, count) {
        let p = list_at(f.ast, ps, i)
        mut t = tl_at(f.ty, types, i)
        let changes = f.ast.d.d[p]
        // mut xs: [T] is a run whose elements change
        if changes == 1 && f.ty.kind.d[t] == K_RUN() { t = ty_make(f.ty, K_MRUN(), f.ty.a.d[t], 0) }
        let v = local_new(f, c, f.ast.a.d[p], p, t, changes, LK_PARAM())
        f.ast.rf.d[p] = ref_make(RK_LOCAL(), v)
    }
}

fn body_clauses(mut f: Front, mut c: Check, list: int, r: int) {
    if list == 0 { return }
    for i in irange(0, list_len(f.ast, list)) {
        let cl = list_at(f.ast, list, i)
        let k = f.ast.a.d[cl]
        let x = f.ast.c.d[cl]
        c.contract = CT_PRE()
        if k == CL_REQUIRES() || k == CL_INVARIANT() { check_to(f, c, x, TY_BOOL(), WHY_CLAUSE(), cl) }
        if k == CL_ENSURES() {
            c.contract = CT_POST()
            let mark = scope_in(c)
            if r != TY_UNIT() {
                let v = local_new(f, c, NM_RESULT(), cl, r, 0, LK_RESULT())
                local_show(f, c, v)
            }
            check_to(f, c, x, TY_BOOL(), WHY_CLAUSE(), cl)
            scope_out(f, c, mark)
        }
        if k == CL_DECREASES() { for j in irange(0, list_len(f.ast, x)) { ck_measure(f, c, list_at(f.ast, x, j)) } }
        c.fl.dead = 0
    }
    c.contract = CT_NONE()
}

// Statements outside of functions: any error leaves them. The last expression of a cell is its value
fn body_script(mut f: Front, mut c: Check, d: int, body: int) {
    c.ret = failing_unit(f)
    let cell = f.de.name.d[d] == NM_CELL() && f.ast.b.d[body] != 0
    if cell { c.us.cell = body }
    c.wk = 0
    c.wa = 0
    if !cell { c.unused = body }
    check_expr(f, c, body, 0)
}

// () ! Error, or () when there is no library
fn failing_unit(mut f: Front) -> int {
    if f.lang.d[LANG_RESULT()] == 0 || f.lang.d[LANG_ERROR()] == 0 { return TY_UNIT() }
    return nom2(f, LANG_RESULT(), TY_UNIT(), ty_make(f.ty, K_NOM(), f.lang.d[LANG_ERROR()], 0))
}

// test "..." { }, test "..." for xs: [int] { }
fn body_test(mut f: Front, mut c: Check, d: int) {
    test_rewrite(f, d)
    let n = f.de.node.d[d]
    let ps = dec(f.ast, n, R_PARAMS())
    let count = list_len(f.ast, ps)
    body_params(f, c, ps, info(f, d, I_PARAMS()), count)
    let mark = scope_in(c)
    for j in irange(0, count) { if f.lo.name.d[c.lo0 + j] != 0 { local_show(f, c, c.lo0 + j) } }
    body_clauses(f, c, dec(f.ast, n, R_CLAUSES()), TY_UNIT())
    c.ret = failing_unit(f)
    let body = dec(f.ast, n, R_BODY())
    if body != 0 {
        // The value of a bench is its work
        if f.de.kind.d[d] != D_BENCH() { c.unused = body }
        check_hint(f, c, body, 0)
    }
    scope_out(f, c, mark)
}

// ---- constants, statics -----------------------------------------------------------------------------------------------------------
fn body_const(mut f: Front, mut c: Check, d: int, k: int) {
    let n = f.de.node.d[d]
    let y = dec(f.ast, n, R_RESULT())
    let x = dec(f.ast, n, R_BODY())
    if x == 0 { return }
    let mark = scope_in(c)
    let want = info(f, d, I_RESULT())
    if want != 0 {
        check_to(f, c, x, want, WHY_TYPE(), y)
        scope_out(f, c, mark)
        if k == D_STATIC() { static_kind(f, d, want) }
        return
    }
    check_hint(f, c, x, 0)
    scope_out(f, c, mark)
    // The type is final before anybody uses it
    finish_types(f, c)
    let s = ty_full(f.ty, seen_type(f, x))
    if s == TY_ERR() { flag_set(f, d, DF_BAD()) }
    info_set(f, d, I_RESULT(), s)
    if k == D_STATIC() { static_kind(f, d, s) }
}

// All state that lives as long as the program is shared by the tasks
fn static_kind(mut f: Front, d: int, ty: int) {
    let t = ty_head(f.ty, ty)
    if t == TY_ERR() { return }
    if f.ty.kind.d[t] == K_NOM() {
        let n = f.ty.a.d[t]
        if n == f.lang.d[LANG_MUTEX()] || n == f.lang.d[LANG_ATOMIC()] || n == f.lang.d[LANG_ONCE()] || n == f.lang.d[LANG_CHANNEL()] { return }
    }
    if is_native(f, pkg_of(f, d)) { return }
    let x = err(f, 346, decl_at(f, d), decl_at(f, d) + f.nm.size.d[f.de.name.d[d]])
    f.dg.got.d[x] = t
    say(f, "a `static` is seen by all tasks, so it is a `Mutex`, an `Atomic`, a `Once` or a `Channel`")
    why(f, x, decl_at(f, d))
    say(f, "a value that never changes is a `const`, one that changes is passed on as a parameter")
    let v = dec(f.ast, f.de.node.d[d], R_BODY())
    let y = dec(f.ast, f.de.node.d[d], R_RESULT())
    if v == 0 || y != 0 { return }
    let z = fix_node(f, x, v, 0)
    if is_number(f, t) || t == TY_BOOL() { say(f, "Atomic(") } else { say(f, "Mutex(") }
    say_node(f, v)
    say(f, ")")
    fix_title(f, z)
    say(f, "a value that tasks may change")
}

// A body uses constant d, whose type nobody has written and whose value nobody has read yet
fn const_first(mut f: Front, mut c: Check, d: int) {
    f.ix.nest += 16
    if f.ix.nest > 850 {
        f.ix.nest -= 16
        flag_set(f, d, DF_BAD())
        let x = err(f, 320, decl_at(f, d), decl_at(f, d) + f.nm.size.d[f.de.name.d[d]])
        say(f, "the types of too many constants depend on each other")
        why(f, x, decl_at(f, d))
        say(f, "write the type of this one")
        return
    }
    let env = f.ix.env
    let at = f.ix.at
    let guard = f.ix.guard
    mut c2 = check_empty()
    check_begin(f, c2)
    check_body(f, c2, d)
    f.ix.nest -= 16
    f.ix.env = env
    f.ix.at = at
    f.ix.guard = guard
    // The variables of that value have numbers of this body
    while c.us.read.n < f.lo.name.n - c.lo0 { uses_none(c) }
    for i in irange(0, c2.us.todo.n) { ints_push(c.us.todo, c2.us.todo.d[i]) }
    for j in irange(0, c2.us.edges.n) { ints_push(c.us.edges, c2.us.edges.d[j]) }
}

fn uses_none(mut c: Check) {
    ints_push(c.us.read, 0)
    ints_push(c.us.before, 0)
    ints_push(c.us.change, 0)
    ints_push(c.us.chnode, 0)
    ints_push(c.us.copyof, 0)
    ints_push(c.us.capof, 0)
    ints_push(c.us.value, 0)
}

// ---- structures -------------------------------------------------------------------------------------------------------------------------
fn body_struct(mut f: Front, mut c: Check, d: int) {
    body_defaults(f, c, info(f, d, I_FIELDS()), info(f, d, I_NFIELDS()))
    let list = dec(f.ast, f.de.node.d[d], R_CLAUSES())
    if list == 0 { return }
    c.contract = CT_STRUCT()
    for i in irange(0, list_len(f.ast, list)) {
        let cl = list_at(f.ast, list, i)
        check_to(f, c, f.ast.c.d[cl], TY_BOOL(), WHY_CLAUSE(), cl)
    }
    c.contract = CT_NONE()
}

fn body_defaults(mut f: Front, mut c: Check, first: int, count: int) {
    for i in irange(0, count) {
        let r = first + i * FI_SIZE()
        let x = f.de.pool.d[r + FI_DEFAULT()]
        if x != 0 && i > 0 && x == f.de.pool.d[r - FI_SIZE() + FI_DEFAULT()] { continue }
        if x != 0 { check_to(f, c, x, f.de.pool.d[r + FI_TYPE()], WHY_DEFAULT(), f.de.pool.d[r + FI_NODE()]) }
    }
}

// ---- the program ----------------------------------------------------------------------------------------------------------------------------
// Everything outside of the library, then what it uses. pkg < 0: the library as well
fn check_program(mut f: Front, all: bool) {
    mut c = check_new(f)
    check_run(f, c, all)
}

// Does d belong to the program, or to the file of the library that is worked on (rush test std/x.rush)?
fn is_mine(f: Front, d: int) -> bool { return pkg_of(f, d) != 1 || (f.src.mine >= 0 && f.modfile.d[f.de.mod.d[d]] == f.src.mine) }
// Tests get so many inputs, made from this seed (std/core/inputs.rush, `rush test --cases N --seed N`). At any time before the tests are lowered
fn test_options(mut f: Front, cases: int, seed: int) {
    for d in irange(1, f.de.kind.n) {
        if f.de.kind.d[d] == D_CONST() && f.de.own.d[d] == 0 && pkg_of(f, d) == 1 {
            if name_is(f.nm, f.ix.nname.d[f.ix.mnode.d[f.de.mod.d[d]]], "inputs") {
                let y = dec(f.ast, f.de.node.d[d], R_BODY())
                if f.ast.k.d[y] == N_INT() && name_is(f.nm, f.de.name.d[d], "INPUTS") { f.ast.a.d[y] = cases }
                if f.ast.k.d[y] == N_INT() && name_is(f.nm, f.de.name.d[d], "FIRST_SEED") { f.ast.a.d[y] = seed }
            }
        }
    }
}

// std.target: ARCH and OS are the names of the machine that the program is built for, not of the one that builds it
fn target_set(mut f: Front) {
    if f.opt.n == 2 { test_options(f, f.opt.d[0], f.opt.d[1]) }
    for d in irange(1, f.de.kind.n) {
        if f.de.kind.d[d] == D_CONST() && f.de.own.d[d] == 0 && pkg_of(f, d) == 1 {
            let node = f.ix.mnode.d[f.de.mod.d[d]]
            let up = f.ix.nup.d[node]
            let target = f.ix.nup.d[up] <= 1 && name_is(f.nm, f.ix.nname.d[node], "target")
            // Tools compile std/core on its own. The memory module
            // needs the same constants without importing std.target.
            let core_mem = up > 1 && f.ix.nname.d[up] == word(f, WR_CORE()) && name_is(f.nm, f.ix.nname.d[node], "mem")
            if target || core_mem {
                let x = dec(f.ast, f.de.node.d[d], R_BODY())
                if name_is(f.nm, f.de.name.d[d], "ENGINE") { target_text(f, x, if (f.va.target & 8) != 0 { "interp" } else { "native" }) }
                if name_is(f.nm, f.de.name.d[d], "ARCH") { target_text(f, x, if (f.va.target & 1) == 1 { "x86_64" } else { "arm64" }) }
                if name_is(f.nm, f.de.name.d[d], "OS") { target_text(f, x, if (f.va.target & 4) == 4 { "windows" } else if (f.va.target & 2) == 2 { "linux" } else { "macos" }) }
            }
        }
    }
}
fn target_text(mut f: Front, x: int, s: str) {
    if f.ast.k.d[x] != N_STR() { return }
    f.ast.a.d[x] = f.src.lits.n
    f.ast.b.d[x] = len(s)
    put_str(f.src.lits, s)
}

fn check_run(mut f: Front, mut c: Check, all: bool) {
    target_set(f)
    let count = f.de.kind.n
    // Constants first: their types are asked for everywhere
    for d in irange(1, count) {
        if f.de.kind.d[d] == D_CONST() || f.de.kind.d[d] == D_STATIC() { if all || is_mine(f, d) { check_body(f, c, d) } }
    }
    for e in irange(1, count) { if all || is_mine(f, e) { check_body(f, c, e) } }
    check_used(f, c)
    http_body_repairs(f, c)
    instances(f, c)
    check_effects(f, c)
}

// The bodies of the library that somebody uses
fn check_used(mut f: Front, mut c: Check) {
    mut i = 0
    while i < c.us.todo.n {
        check_body(f, c, c.us.todo.d[i])
        i += 1
    }
    c.us.todo.n = 0
}
