// Chains with a name: `let c = xs.map(f)`. Used once they compute nothing until then. When their elements are stored where the
// variable is declared (spec 2.5) is decided there, from the rest of the block, so that every use knows the type of the List.

// Does the chain of type t call a function for its elements? Without one a second walk costs no more than reading a list
fn calls_for_items(mut f: Front, ty: int, depth: int) -> bool {
    let t = ty_head(f.ty, ty)
    let k = f.ty.kind.d[t]
    if k == K_FN() || k == K_DFN() { return true }
    if k != K_NOM() || depth > 12 { return false }
    let d = f.ty.a.d[t]
    if f.de.kind.d[d] == D_STRUCT() {
        sig(f, d)
        // struct Mapped<S, T, U> { from: S, make: fn(T) -> U }
        let first = info(f, d, I_FIELDS())
        for j in irange(0, info(f, d, I_NFIELDS())) {
            let fk = f.ty.kind.d[f.de.pool.d[first + j * FI_SIZE() + FI_TYPE()]]
            if fk == K_FN() || fk == K_DFN() { return true }
        }
    }
    let list = f.ty.b.d[t]
    for i in irange(0, tl_len(f.ty, list)) { if calls_for_items(f, tl_at(f.ty, list, i), depth + 1) { return true } }
    return false
}

// A function of the core besides print does nothing but compute; of others their text tells it
fn may_act(mut f: Front, d: int) -> bool {
    if pkg_of(f, d) != 1 { return !is_calm(f, d) }
    if d == f.lang.d[LANG_PRINT()] { return true }
    return !has_flag(f, d, DF_PRELUDE()) && f.de.own.d[d] == 0 && clause_uses(f, d) != 0
}

// Do the functions given to the chain v act on something: change a variable of the code around them, or perhaps have an effect?
// The nodes of v lie between `first` and v
fn chain_acts(mut f: Front, c: Check, v: int, first: int) -> bool {
    for x in irange(first, v + 1) {
        let k = f.ast.k.d[x]
        if k == N_CLOSURE() {
            let q = f.ast.d.d[x]
            if q >= c.lo0 { if c.us.chnode.d[q - c.lo0] != 0 { return true } }
        }
        let r = f.ast.rf.d[x]
        if (k == N_CALL() || k == N_NAME()) && (rk(r) == RK_DECL() || (k == N_CALL() && rk(r) == RK_METHOD())) {
            let d = rnum(r)
            if f.de.kind.d[d] == D_FN() { if may_act(f, d) { return true } }
        }
        if k == N_CALL() && rk(r) == RK_CALLVAL() { return true }
    }
    return false
}

// 0.. without an end cannot be stored
fn chain_endless(f: Front, v: int, first: int) -> bool {
    mut open = false
    for x in irange(first, v + 1) {
        let k = f.ast.k.d[x]
        if k == N_RANGE() && f.ast.b.d[x] == 0 { open = true }
        if k == N_FIELD() {
            let name = f.ast.b.d[x]
            if name_is(f.nm, name, "take") || name_is(f.nm, name, "take_while") || name_is(f.nm, name, "zip") { return false }
            if name_is(f.nm, name, "cycle") || name_is(f.nm, name, "repeat") { open = true }
        }
    }
    return open
}

// The rest of the block has not been resolved yet. A pattern with the same
// name hides the outer variable in its own scope, after its initializer.
fn chain_hidden(f: Front, n: int, x: int, block: int) -> bool {
    let at = f.ast.at.d[x]
    for p in irange(n + 1, x) {
        if f.ast.k.d[p] != P_BIND() || f.ast.a.d[p] != f.ast.a.d[x] { continue }
        mut y = around(f, p)
        while y != 0 && y <= block {
            let k = f.ast.k.d[y]
            if k == N_LET() && at < f.ast.to.d[y] { break }
            if k == N_BLOCK() || k == N_ARM() {
                if at >= f.ast.at.d[y] && at < f.ast.to.d[y] { return true }
                break
            }
            if k == N_CLOSURE() || k == N_FOR() || k == N_WHILE() || k == N_IF() {
                let body = if k == N_IF() { f.ast.b.d[y] } else { f.ast.c.d[y] }
                if at >= f.ast.at.d[body] && at < f.ast.to.d[body] { return true }
                break
            }
            y = around(f, y)
        }
    }
    return false
}

// Is the name used behind statement n more than once, or in a loop or closure that does not contain the declaration? c.len() alone counts nothing
fn chain_again(f: Front, c: Check, n: int, name: int) -> bool {
    if c.us.block == 0 { return false }
    let from = f.ast.to.d[n]
    let to = f.ast.to.d[c.us.block]
    mut use1 = 0
    // Nodes are made in the order of the text, a block behind what is in it
    for x in irange(n + 1, c.us.block) {
        if f.ast.k.d[x] == N_NAME() && f.ast.a.d[x] == name {
            let at = f.ast.at.d[x]
            if at >= from && at < to && !only_counted(f, x) && !chain_hidden(f, n, x, c.us.block) {
                if use1 != 0 && at != f.ast.at.d[use1] { return true }
                use1 = x
            }
        }
    }
    if use1 == 0 { return false }
    let p = f.ast.at.d[use1]
    for y in irange(use1 + 1, c.us.block) {
        let k = f.ast.k.d[y]
        mut inside = 0
        if k == N_FOR() || k == N_WHILE() { inside = f.ast.c.d[y] }
        if k == N_LOOP() { inside = f.ast.a.d[y] }
        if k == N_CLOSURE() { inside = f.ast.c.d[y] }
        if inside != 0 { if f.ast.at.d[inside] <= p && f.ast.to.d[inside] > p { return true } }
        if k == N_WHILE() { let w = f.ast.a.d[y] ; if f.ast.at.d[w] <= p && f.ast.to.d[w] > p { return true } }
    }
    return false
}
fn only_counted(f: Front, x: int) -> bool {
    // x.len(): the name, a dot, len, (
    mut p = f.ast.to.d[x]
    let s = ".len()"
    for i in irange(0, 6) { if f.src.text.d[p + i] != s[i] { return false } }
    return true
}

// A single use by position needs a list too. A later repair at the subscript
// would hide the allocation note on the declaration.
fn chain_indexed(f: Front, c: Check, n: int, name: int) -> bool {
    if c.us.block == 0 { return false }
    for x in irange(n + 1, c.us.block) {
        if f.ast.k.d[x] != N_INDEX() { continue }
        let a = f.ast.a.d[x]
        if f.ast.k.d[a] != N_NAME() || f.ast.a.d[a] != name { continue }
        if f.ast.at.d[a] >= f.ast.to.d[n] && f.ast.at.d[a] < f.ast.to.d[c.us.block] && !chain_hidden(f, n, a, c.us.block) { return true }
    }
    return false
}

// let c = <chain v of type t>, statement n, first node of v. The type of the variable, after v got `.collect()` or, for a chain that is moved by
// hand (mut), `.iter()` behind it
fn chain_named(mut f: Front, mut c: Check, n: int, p: int, v: int, t: int, first: int) -> int {
    let h = ty_head(f.ty, t)
    if f.ast.k.d[p] != P_BIND() || f.ast.b.d[p] != 0 || h == TY_ERR() || f.lang.d[LANG_CURSOR()] == 0 { return t }
    if f.ty.kind.d[h] != K_NOM() { return t }
    if is_nom(f, h, f.lang.d[LANG_RANGE()]) || is_nom(f, h, f.lang.d[LANG_CURSOR()]) || is_container(f, h) { return t }
    let item = chain_item(f, c, h, v)
    if item == 0 { return t }
    if f.ast.c.d[p] != 0 {
        // it.next() moves on in the variable itself
        if f.ast.k.d[v] == N_MUT() || seq_of(f, h, item, LANG_ITER()) { return t }
        return chain_then(f, c, n, v, h, c.nm.d[CN_ITER()], 0)
    }
    if chain_endless(f, v, first) { return t }
    let indexed = chain_indexed(f, c, n, f.ast.a.d[p])
    if !indexed && !calls_for_items(f, h, 0) && !is_text(f, item) { return t }
    let acts = chain_acts(f, c, v, first)
    if !indexed && !acts && !chain_again(f, c, n, f.ast.a.d[p]) { return t }
    note_stored(f, v, f.ast.a.d[p], acts, indexed)
    return chain_then(f, c, n, v, h, name_of_str(f.nm, "collect"), nom1(f, LANG_LIST(), item))
}

// The value of the statement becomes v.name()
fn chain_then(mut f: Front, mut c: Check, n: int, v: int, t: int, name: int, want: int) -> int {
    let at = f.ast.at.d[v]
    let to = f.ast.to.d[v]
    let fld = node3(f.ast, N_FIELD(), at, to, v, name, 0)
    let call1 = node3(f.ast, N_CALL(), at, to, fld, 0, 0)
    f.ast.c.d[n] = call1
    let u = call_method(f, c, call1, fld, v, t, want)
    if want != 0 { return convert(f, c, call1, u, want, WHY_LOCAL(), 0) }
    return ty_head(f.ty, u)
}

// List, Map, Set and the other owners of elements
fn is_container(mut f: Front, t: int) -> bool {
    if is_list(f, t) || is_string(f, t) || map_kind(f, t) != 0 || is_opt(f, t) || is_res(f, t) { return true }
    let d = f.ty.a.d[t]
    // The structures of chains are hidden in the library; what a program can name (Channel, Soa) is a thing of its own
    if pkg_of(f, d) != 1 || is_pub(f, d) || f.de.kind.d[d] != D_STRUCT() { return true }
    sig(f, d)
    let list = info(f, d, I_FIELDS())
    for i in irange(0, info(f, d, I_NFIELDS())) {
        // What owns memory is no chain: it holds a pointer or a list itself
        let ft = ty_head(f.ty, f.de.pool.d[list + i * FI_SIZE() + FI_TYPE()])
        if f.ty.kind.d[ft] == K_PTR() || is_list(f, ft) { return true }
    }
    return false
}

fn note_stored(mut f: Front, v: int, name: int, acts: bool, indexed: bool) {
    let d = err(f, 1201, f.ast.at.d[v], f.ast.to.d[v])
    say(f, "the elements of ")
    tell_name(f, name)
    if indexed { say(f, " are stored here because they are accessed by index") }
    else if acts { say(f, " are stored here, because a function that computes them may do something else as well: change a variable, print") } else { say(f, " are stored here, because they are used more than once") }
    if is_tight(f, v) { fix_behind(f, d, v, b2i(indexed)) } else { fix_node(f, d, v, b2i(indexed)) ; say_operand(f, v) }
    say(f, ".collect()")
}
