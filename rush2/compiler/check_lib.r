// What programs mean by names of the library that do something else: http.serve with a used result, dict(a=1), the status of an answer.

// Only declarations in the named module directly under std. A local Db or Method has no such conventions.
fn std_member(f: Front, d: int, module: str, name: str) -> bool {
    if d <= 0 || pkg_of(f, d) != 1 || !name_is(f.nm, f.de.name.d[d], name) { return false }
    let m = f.ix.mnode.d[f.de.mod.d[d]]
    return f.ix.nup.d[m] == 1 && name_is(f.nm, f.ix.nname.d[m], module)
}

// An application can add its own methods even to a library type. Resolve the proposed
// call without leaving behind type variables for the callback of map_err.
fn library_method(mut f: Front, ty: int, name: str) -> bool {
    let mark = trail_open(f)
    mut found = ints_new(4)
    let count = method_find(f, ty, name_of_str(f.nm, name), found)
    let ok = count == 1 && pkg_of(f, found.d[0]) == 1
    trail_close(f, mark, false)
    return ok
}

// A direct query or execution on sql.Db may propagate to the unit variant Storage.
// try_error has already tried From. Keep the mapping local to this operation and check it again as ordinary code.
fn sql_storage(mut f: Front, c: Check, d: int, n: int, e: int, to: int, en: int) -> bool {
    if !is_nom(f, e, f.lang.d[LANG_ERROR()]) || f.de.kind.d[en] != D_ENUM() || pkg_of(f, en) != 0 { return false }
    let call = f.ast.a.d[n]
    if f.ast.k.d[call] != N_CALL() || rk(f.ast.rf.d[call]) != RK_METHOD() { return false }
    let g = rnum(f.ast.rf.d[call])
    if !std_member(f, g, "sql", "query") && !std_member(f, g, "sql", "execute") { return false }
    let ty = self_type(f, g)
    if f.ty.kind.d[ty] != K_NOM() || !std_member(f, f.ty.a.d[ty], "sql", "Db") { return false }
    let name = f.de.name.d[en]
    if c.vis.d[name] != 0 || name_decl(f, c.module, name, f.ast.at.d[n]) != en { return false }
    let v = variant_find(f, en, name_of_str(f.nm, "Storage"))
    if v < 0 || f.de.pool.d[variant_rec(f, en, v) + VI_NFIELDS()] != 0 { return false }
    if !library_method(f, seen_type(f, call), "map_err") { return false }
    fix_behind(f, d, call, 1)
    say(f, ".map_err(|_| ")
    say_ty(f, to)
    say(f, ".Storage)")
    return true
}

// Find the name in json.parse<T>(arg), preserving all type arguments and options.
fn json_reader(f: Front, arg: int) -> int {
    let a = around(f, arg)
    if f.ast.k.d[a] != N_ARG() || f.ast.a.d[a] != arg || f.ast.rf.d[a] != ref_make(RK_FIELD(), 0) { return 0 }
    let call = around(f, a)
    if f.ast.k.d[call] != N_CALL() || rk(f.ast.rf.d[call]) != RK_DECL() || !std_member(f, rnum(f.ast.rf.d[call]), "json", "parse") { return 0 }
    mut field = f.ast.a.d[call]
    if f.ast.k.d[field] == N_INST() { field = f.ast.a.d[field] }
    if f.ast.k.d[field] != N_FIELD() || !name_is(f.nm, f.ast.b.d[field], "parse") { return 0 }
    return field
}

// HTTP methods have a unique wire spelling. Bodies are arbitrary bytes. Wait for the
// callee's body before deciding whether its existing parser can also check UTF-8.
fn http_arg(mut f: Front, mut c: Check, d: int, n: int, t: int, p: int) -> bool {
    if f.ty.kind.d[t] == K_NOM() && std_member(f, f.ty.a.d[t], "http", "Method") {
        if !library_method(f, t, "as_str") { return false }
        fix_node(f, d, n, 1)
        say_operand(f, n)
        say(f, ".as_str()")
        return true
    }
    if p == 0 || f.ast.k.d[n] != N_FIELD() || !name_is(f.nm, f.ast.b.d[n], "body") || part_of_run(f, t) != TY_U8() { return false }
    let r = ty_head(f.ty, seen_type(f, f.ast.a.d[n]))
    if f.ty.kind.d[r] != K_NOM() { return false }
    let obj = f.ty.a.d[r]
    if !std_member(f, obj, "http", "Request") && !std_member(f, obj, "http", "Response") { return false }
    let field = json_reader(f, n)
    if field != 0 {
        fix(f, d, name_at(f, field), f.ast.to.d[field], 1)
        say(f, "parse_bytes")
        return true
    }
    let g = c.us.callee
    if g <= 0 || f.de.kind.d[g] != D_FN() || f.de.mod.d[g] != c.module || is_pub(f, g) || f.de.own.d[g] != 0 { return false }
    if f.ast.ty.d[p] != TY_STR() || f.ast.b.d[p] == 0 || f.ast.c.d[p] != 0 || f.ast.d.d[p] != 0 { return false }
    ints_push(c.us.mp.bodies, d)
    ints_push(c.us.mp.bodies, g)
    ints_push(c.us.mp.bodies, p)
    return false
}

// A private text parameter used only as json.parse<T>(text) can take bytes instead.
// The same Result now covers invalid UTF-8, so no new early return or trap is needed.
fn http_body_repairs(mut f: Front, mut c: Check) {
    mut i = 0
    while i < c.us.mp.bodies.n {
        let d = c.us.mp.bodies.d[i]
        let g = c.us.mp.bodies.d[i + 1]
        let p = c.us.mp.bodies.d[i + 2]
        i += 3
        let local = f.ast.rf.d[p]
        if d >= f.dg.code.n || f.dg.code.d[d] != 308 || rk(local) != RK_LOCAL() || f.de.state.d[g] != 4 { continue }
        let index = rnum(local) - info(f, g, I_LOCALS())
        if index < 0 || index >= info(f, g, I_NPAR()) || param_node(f, g, index) != p { continue }
        let body = dec(f.ast, f.de.node.d[g], R_BODY())
        mut arg = 0
        for j in irange(p + 1, body + 1) {
            if f.ast.k.d[j] == N_NAME() && f.ast.rf.d[j] == local {
                if arg != 0 { arg = 0 ; break }
                arg = j
            }
        }
        if arg == 0 { continue }
        let field = json_reader(f, arg)
        if field == 0 { continue }
        fix_node(f, d, f.ast.b.d[p], 1)
        say(f, "[u8]")
        fix_also(f, name_at(f, field), f.ast.to.d[field])
        say(f, "parse_bytes")
    }
    c.us.mp.bodies.n = 0
}

// A binding that only keeps a server alive needs the server itself, not
// a task racing the next statement to bind the port. Leave explicit tasks,
// uses of the task and scopes that cannot propagate a listen error alone.
fn server_guard(f: Front, c: Check, call: int) -> int {
    let task = around(f, call)
    if f.ast.k.d[task] != N_SPAWN() || f.ast.a.d[task] != call { return 0 }
    let s = around(f, task)
    if f.ast.k.d[s] != N_LET() || f.ast.c.d[s] != task || f.ast.b.d[s] != 0 || f.ast.d.d[s] != 0 { return 0 }
    let p = f.ast.a.d[s]
    if f.ast.k.d[p] != P_BIND() || f.ast.b.d[p] != 0 || f.ast.c.d[p] != 0 { return 0 }
    let r = ty_head(f.ty, c.ret)
    if c.contract != 0 || par_round(c) != 0 || !is_res(f, r) || !is_nom(f, nom_arg(f, r, 1), f.lang.d[LANG_ERROR()]) { return 0 }
    let block = around(f, s)
    if f.ast.k.d[block] != N_BLOCK() { return 0 }
    for i in irange(s + 1, block) {
        if f.ast.k.d[i] == N_NAME() && f.ast.a.d[i] == f.ast.a.d[p] { return 0 }
    }
    return task
}

// `let s = http.serve(…)`, `spawn http.serve(…)`: serve never comes back while all goes well; the server that is used further on is http.start
fn serve_meant(mut f: Front, mut c: Check, v: int) {
    mut x = v
    if f.ast.k.d[x] == N_TRY() { x = f.ast.a.d[x] }
    if f.ast.k.d[x] != N_CALL() { return }
    let g = f.ast.a.d[x]
    if f.ast.k.d[g] != N_FIELD() { return }
    let m = f.ast.a.d[g]
    if f.ast.k.d[m] != N_NAME() || !name_is(f.nm, f.ast.b.d[g], "serve") { return }
    if !name_is(f.nm, f.ast.a.d[m], "http") || c.vis.d[f.ast.a.d[m]] != 0 { return }
    let r = name_find(f, c.module, f.ast.a.d[m], f.ast.at.d[m])
    if rk(r) != RK_MODULE() { return }
    if f.ix.npkg.d[rnum(r)] != 1 { return }
    let d = err(f, 205, name_at(f, g), f.ast.to.d[g])
    say(f, "`http.serve` answers until the program ends and gives nothing back; the server that runs beside the program is `http.start`")
    let task = server_guard(f, c, x)
    if task != 0 {
        let at = f.ast.at.d[task]
        mut to = at + 5
        while to < f.ast.at.d[x] && (f.src.text.d[to] == 32 || f.src.text.d[to] == 9) { to += 1 }
        fix(f, d, at, to, 1)
        fix_also(f, name_at(f, g), f.ast.to.d[g])
    } else { fix(f, d, name_at(f, g), f.ast.to.d[g], 1) }
    say(f, "start")
    if task != 0 {
        fix_also(f, f.ast.to.d[x], f.ast.to.d[x])
        say(f, "?")
    }
    f.ast.b.d[g] = name_of_str(f.nm, "start")
}

// dict(a=1, b=2) of Python: {"a": 1, "b": 2}. The call becomes the map
fn dict_meant(mut f: Front, mut c: Check, n: int, g: int) -> bool {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    if count == 0 || !name_is(f.nm, f.ast.a.d[g], "dict") { return false }
    for i in irange(0, count) { let a0 = list_at(f.ast, list, i) ; if f.ast.b.d[a0] == 0 || f.ast.c.d[a0] != 0 { return false } }
    if name_find(f, c.module, f.ast.a.d[g], f.ast.at.d[g]) != 0 { return false }
    let d = err_at(f, 205, n)
    say(f, "a map is written `{key: value}`")
    fix_node(f, d, n, 1)
    say(f, "{")
    for j in irange(0, count) {
        let a = list_at(f.ast, list, j)
        if j > 0 { say(f, ", ") }
        say_quote(f)
        say_name(f, f.ast.b.d[a])
        say_quote(f)
        say(f, ": ")
        say_node(f, f.ast.a.d[a])
        let key = node3(f.ast, N_STR(), f.ast.at.d[a], f.ast.at.d[a] + f.nm.size.d[f.ast.b.d[a]], 0, 0, 0)
        f.ast.k.d[a] = N_PAIR()
        f.ast.b.d[a] = f.ast.a.d[a]
        f.ast.a.d[a] = key
    }
    say(f, "}")
    f.ast.k.d[n] = N_MAP()
    f.ast.a.d[n] = list
    f.ast.b.d[n] = 0
    return true
}

// N6: r.status of an answer is below 400 always, because http.get makes an Err of the others, unless the program says `check: false` somewhere.
// Once for each program
fn note_status(mut f: Front, c: Check, n: int, d: int) {
    if f.ix.mpkg.d[c.module] == 1 || pkg_of(f, d) != 1 || !name_is(f.nm, f.ast.b.d[n], "status") || !name_is(f.nm, f.de.name.d[d], "Response") { return }
    if tab_first(f.ix.tab, KT_TOLD(), 0 - 1604) >= 0 { return }
    tab_add(f.ix.tab, KT_TOLD(), 0 - 1604, 1)
    mut asks = false
    let check = name_of_str(f.nm, "check")
    let http = name_of_str(f.nm, "http")
    // The tokens of the files of this program
    for i in irange(f.src.ft.d[f.modfile.d[c.module]], f.src.tk.n - 2) {
        if f.src.tk.d[i] != TK_NAME() { continue }
        if f.src.tv.d[i] == check && (f.src.tk.d[i + 1] == PU_COLON() || f.src.tk.d[i + 1] == PU_EQ()) && f.src.tk.d[i + 2] == KW_FALSE() { return }
        if f.src.tv.d[i] == http && f.src.tk.d[i + 1] == PU_DOT() {
            let w = f.src.tv.d[i + 2]
            if name_is(f.nm, w, "get") || name_is(f.nm, w, "post") || name_is(f.nm, w, "put") || name_is(f.nm, w, "patch") || name_is(f.nm, w, "delete") || name_is(f.nm, w, "send") { asks = true }
            if name_is(f.nm, w, "serve") || name_is(f.nm, w, "start") { return }
        }
    }
    if !asks { return }
    err_at(f, 1604, n)
    say(f, "this status is always below 400: a request gives an `Err` for the others; with `check: false` in the call every answer comes back")
}
