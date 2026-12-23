// What programs mean by names of the library that do something else: http.serve with a used result, dict(a=1), the status of an answer.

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
    fix(f, d, name_at(f, g), f.ast.to.d[g], 1)
    say(f, "start")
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
