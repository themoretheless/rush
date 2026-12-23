// Does a function of the program do nothing but compute? Asked while bodies are still being checked, so the answer comes from its text alone: a name in
// it stands for all functions of the program with that name, and all of them have to be calm. A wrong "no" only stores a list (check_chain.r); a wrong
// "yes" must not happen. Of the library only modules count that work on values alone, whatever their functions are given. Values that can do something
// by themselves (functions, dyn, Mutex, Channel, files) are refused in the parameters, and to get one inside takes the name of another module, so
// the methods of the library need no look. What no name shows (operators, conversions, Show) are functions in impls of traits: those of the program
// are read with every question.

fn calm_modules() -> str { return " char cmp decimal deque duration hash heap list map named num option partial pool reduce seq simd soa sort sorted text unicode math geo geom linalg color stats " }

// A module of the program, or one of the library that is in the list above
fn calm_module(f: Front, node: int) -> bool {
    if f.ix.npkg.d[node] != 1 { return true }
    let name = f.ix.nname.d[node]
    let words = calm_modules()
    let size = f.nm.size.d[name]
    for i in irange(0, len(words) - size - 1) {
        if words[i] != 32 || words[i + size + 1] != 32 { continue }
        mut same = true
        for j in irange(0, size) { if words[i + 1 + j] != f.nm.text.d[f.nm.start.d[name] + j] { same = false } }
        if same { return true }
    }
    return false
}

fn calm_enter(mut f: Front) {
    while f.ix.calm.first.n <= f.nm.size.n { ints_push(f.ix.calm.first, 0 - 1) }
    while f.ix.calm.done < f.de.kind.n {
        let d = f.ix.calm.done
        let name = f.de.name.d[d]
        let k = f.de.kind.d[d]
        let fits = name > 0 && (k == D_FN() || k == D_STATIC() || k == D_STRUCT() || k == D_ENUM() || k == D_ALIAS())
        ints_push(f.ix.calm.next, if fits { f.ix.calm.first.d[name] } else { 0 - 1 })
        ints_push(f.ix.calm.mark, 0)
        if fits { f.ix.calm.first.d[name] = d }
        f.ix.calm.done += 1
        let own = f.de.own.d[d]
        if k == D_FN() && own != 0 && pkg_of(f, d) != 1 { if f.de.kind.d[own] == D_IMPL() { if dec(f.ast, f.de.node.d[own], R_TRAIT()) != 0 { ints_push(f.ix.calm.user, d) } } }
    }
}

// Can a value of this type do nothing but be read? Unknown kinds: no
fn calm_type(mut f: Front, ty: int, depth: int) -> bool {
    let t = ty_head(f.ty, ty)
    let k = f.ty.kind.d[t]
    if k == K_FIXED() || k == K_NUM() || k == K_SIMD() { return true }
    if depth > 6 { return false }
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() || k == K_MUT() { return calm_type(f, f.ty.a.d[t], depth + 1) }
    if k == K_TUPLE() {
        for i in irange(0, tl_len(f.ty, f.ty.a.d[t])) { if !calm_type(f, tl_at(f.ty, f.ty.a.d[t], i), depth + 1) { return false } }
        return true
    }
    if k != K_NOM() { return false }
    let list = f.ty.b.d[t]
    for i in irange(0, tl_len(f.ty, list)) { if !calm_type(f, tl_at(f.ty, list, i), depth + 1) { return false } }
    if is_opt(f, t) || is_list(f, t) || is_string(f, t) || map_kind(f, t) != 0 || is_nom(f, t, f.lang.d[LANG_RANGE()]) { return true }
    let d = f.ty.a.d[t]
    if f.de.kind.d[d] != D_STRUCT() || !calm_module(f, f.ix.mnode.d[f.de.mod.d[d]]) { return false }
    sig(f, d)
    if has_flag(f, d, DF_RESOURCE()) { return false }
    let first = info(f, d, I_FIELDS())
    for j in irange(0, info(f, d, I_NFIELDS())) {
        let u = f.de.pool.d[first + j * FI_SIZE() + FI_TYPE()]
        // The types in the place of its parameters were looked at above
        if f.ty.kind.d[ty_head(f.ty, u)] != K_PAR() { if !calm_type(f, u, depth + 1) { return false } }
    }
    return true
}

// A name in a text may mean declaration d: false when that can do something
fn calm_named(mut f: Front, d: int, ask: int) -> bool {
    if pkg_of(f, d) == 1 { return calm_module(f, f.ix.mnode.d[f.de.mod.d[d]]) }
    let k = f.de.kind.d[d]
    if k == D_STATIC() || k == D_ALIAS() { return false }
    if k != D_FN() || f.ix.calm.mark.d[d] == 1 || f.ix.calm.mark.d[d] == 0 - ask { return true }
    f.ix.calm.mark.d[d] = 0 - ask
    ints_push(f.ix.calm.walk, d)
    return true
}

// The declarations of the program with this name
fn calm_all(mut f: Front, name: int, ask: int) -> bool {
    mut e = f.ix.calm.first.d[name]
    while e >= 0 {
        if pkg_of(f, e) != 1 { if !calm_named(f, e, ask) { return false } }
        e = f.ix.calm.next.d[e]
    }
    return true
}

// A bare name, seen from module m: also a declaration or a module of the library
fn calm_bare(mut f: Front, m: int, name: int, at: int, ask: int) -> bool {
    let here = tab_first(f.ix.tab, KT_MODULE(m), name)
    if here >= 0 { if f.ix.tab.val.d[here] > 0 { if !calm_named(f, f.ix.tab.val.d[here], ask) { return false } } }
    let known = tab_first(f.ix.tab, KT_PRELUDE(), name)
    if known >= 0 { if !calm_named(f, f.ix.tab.val.d[known], ask) { return false } }
    let single = library_type(f, name)
    if single != 0 { if !calm_named(f, single, ask) { return false } }
    let node = module_find(f, m, name, at)
    if node >= 0 { return calm_module(f, node) }
    return true
}

// Function d of the queue: is there nothing in it that acts? What it names comes into the queue
fn calm_text(mut f: Front, d: int, ask: int) -> bool {
    let n = f.de.node.d[d]
    if (dec(f.ast, n, R_FLAGS()) & RF_EXTERN()) != 0 { return false }
    sig(f, d)
    let pars = info(f, d, I_PARAMS())
    for i in irange(0, tl_len(f.ty, pars)) { if !calm_type(f, tl_at(f.ty, pars, i), 0) { return false } }
    let body = dec(f.ast, n, R_BODY())
    // A function of a trait without a body: its impls have the same name
    if body == 0 { return f.de.own.d[d] != 0 }
    for x in irange(first_node(f, body), body + 1) {
        let k = f.ast.k.d[x]
        if k == N_SPAWN() || k == N_SCOPE() || k == N_ATTEMPT() || k == N_REGION() || k == N_TLET() || k == N_ERROR() || k == N_HOLE() { return false }
        if k == N_NAME() { if !calm_all(f, f.ast.a.d[x], ask) || !calm_bare(f, f.de.mod.d[d], f.ast.a.d[x], f.ast.at.d[x], ask) { return false } }
        if k == N_FIELD() { if !calm_all(f, f.ast.b.d[x], ask) { return false } }
    }
    return true
}

fn is_calm(mut f: Front, d: int) -> bool {
    calm_enter(f)
    if f.ix.calm.mark.d[d] == 1 { return true }
    f.ix.calm.asks += 1
    let ask = f.ix.calm.asks
    f.ix.calm.walk.n = 0
    calm_named(f, d, ask)
    for i in irange(0, f.ix.calm.user.n) { calm_named(f, f.ix.calm.user.d[i], ask) }
    mut at = 0
    while at < f.ix.calm.walk.n {
        if at > 2000 || !calm_text(f, f.ix.calm.walk.d[at], ask) { return false }
        at += 1
    }
    for i in irange(0, at) { f.ix.calm.mark.d[f.ix.calm.walk.d[i]] = 1 }
    return true
}
