// Literals of maps, and values that become Json.
//
// {k: v} makes the map that is wanted, otherwise a Map<K, V> of the common types; values without one are Json. Where a Json is
// wanted, the literal is a map of texts to Json, a [..] a run of Json, and CV_JSON behind it calls Json.from.

// The types of keys and values of a map type of the library: 1 = Map or SortedMap, 2 = Json, 0 = something else
fn map_kind(f: Front, w: int) -> int {
    if w == 0 || f.ty.kind.d[w] != K_NOM() { return 0 }
    let d = f.ty.a.d[w]
    if d == f.lang.d[LANG_JSON()] { return 2 }
    if d == f.lang.d[LANG_MAP()] { return 1 }
    if pkg_of(f, d) == 1 && name_is(f.nm, f.de.name.d[d], "SortedMap") { return 1 }
    return 0
}

fn is_json(f: Front, t: int) -> bool { return is_nom(f, t, f.lang.d[LANG_JSON()]) }

// `{}` where a value stands is an empty map: behind =, as an argument, an element, a part
fn empty_map(mut f: Front, n: int) {
    if f.ast.k.d[n] != N_BLOCK() || f.ast.b.d[n] != 0 { return }
    if list_len(f.ast, f.ast.a.d[n]) != 0 { return }
    f.ast.k.d[n] = N_MAP()
    f.ast.a.d[n] = 0
}

fn ck_map(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let wk = c.wk
    let wa = c.wa
    let list = f.ast.a.d[n]
    let count = list_len(f.ast, list)
    if f.lang.d[LANG_MAP()] == 0 { return typed(f, c, n, TY_ERR()) }
    let w = want_inner(f, want)
    let kind = map_kind(f, w)
    mut kt = 0
    mut vt = 0
    if kind == 1 { kt = nom_arg(f, w, 0) ; vt = nom_arg(f, w, 1) }
    if kind == 2 { kt = TY_STR() ; vt = w }
    let base = c.work.n
    mut ks = TY_NEVER()
    mut vs = TY_NEVER()
    for i in irange(0, count) {
        let p = list_at(f.ast, list, i)
        let k = f.ast.a.d[p]
        let v = f.ast.b.d[p]
        if f.ast.c.d[p] == 0 && f.ast.k.d[k] == N_NAME() {
            // Behind a first key that is a value, a visible name is a value too
            if f.ast.b.d[n] == 1 || (c.vis.d[f.ast.a.d[k]] == 0 && name_find(f, c.module, f.ast.a.d[k], f.ast.at.d[k]) == 0) { key_name(f, c, k) }
        }
        empty_map(f, v)
        if kt != 0 {
            check_to(f, c, k, kt, wk, wa)
            check_to(f, c, v, vt, wk, wa)
        } else {
            mut hk = 0
            mut hv = 0
            if ks > TY_NEVER() { hk = ks }
            if vs > TY_NEVER() { hv = vs }
            let a = check_hint(f, c, k, hk)
            let b = check_hint(f, c, v, hv)
            ints_push(c.work, k)
            ints_push(c.work, a)
            ints_push(c.work, v)
            ints_push(c.work, b)
            ks = map_common(f, ks, a)
            vs = map_common(f, vs, b)
        }
        f.ast.ty.d[p] = TY_UNIT()
    }
    if kt == 0 {
        if count == 0 { ks = fresh(f, VC_ANY(), n) ; vs = fresh(f, VC_ANY(), n) }
        // 0 = the values have no common type
        if vs == 0 - 1 { vs = 0 ; if f.lang.d[LANG_JSON()] != 0 { vs = ty_make(f.ty, K_NOM(), f.lang.d[LANG_JSON()], 0) } }
        mut i2 = base
        while i2 < c.work.n {
            let have = c.work.d[i2 + 1]
            mut to = vs
            mut first = c.work.d[base + 2]
            if ((i2 - base) & 2) == 0 { to = ks ; first = c.work.d[base] }
            if to == 0 || to == 0 - 1 {
                // The first one says what is wanted
                mut f0 = c.work.d[base + 3]
                if ((i2 - base) & 2) == 0 { f0 = c.work.d[base + 1] }
                convert(f, c, c.work.d[i2], have, f0, WHY_OTHER(), first)
            } else { if have != TY_ERR() && to != TY_ERR() { convert(f, c, c.work.d[i2], have, to, WHY_OTHER(), first) } }
            i2 += 2
        }
        c.work.n = base
        if ks <= 0 || vs <= 0 { return typed(f, c, n, TY_ERR()) }
        kt = ty_head(f.ty, ks)
        vt = ty_head(f.ty, vs)
        if is_string(f, kt) == false && kt == TY_NEVER() { kt = TY_STR() }
    }
    mut t = w
    if kind != 1 { t = nom2(f, LANG_MAP(), kt, vt) }
    map_uses(f, c, t, n)
    return typed(f, c, n, t)
}

// -1 = there is none
fn map_common(mut f: Front, x: int, y: int) -> int {
    if x == TY_ERR() || y == TY_ERR() { return TY_ERR() }
    if x < 0 { return x }
    let t = common_type(f, x, y)
    if t == 0 { return 0 - 1 }
    return t
}

// {a: 1}: the key is the text "a" in one language and the value of a in another
fn key_name(mut f: Front, mut c: Check, k: int) {
    let name = f.ast.a.d[k]
    let seen = c.vis.d[name] != 0
    let d = err_at(f, 201, k)
    say(f, "a text as a key stands in quotation marks: ")
    put(f.dg.text, 96)
    put(f.dg.text, 34) ; say_name(f, name) ; put(f.dg.text, 34)
    put(f.dg.text, 96)
    let x = fix_node(f, d, k, b2i(!seen))
    put(f.dg.text, 34) ; say_name(f, name) ; put(f.dg.text, 34)
    if seen {
        fix_title(f, x)
        say(f, "the text is the key")
        why(f, d, f.ast.at.d[f.lo.node.d[c.vis.d[name]]])
        say(f, "there is a variable with this name")
        let y = fix_node(f, d, k, 0)
        say(f, "(") ; say_name(f, name) ; say(f, ")")
        fix_title(f, y)
        say(f, "the value of the variable is the key")
    }
    // It goes on as a text
    f.ast.k.d[k] = N_STR()
    f.ast.a.d[k] = 0
    f.ast.b.d[k] = 0
}

// What the literal calls: new and insert of the map
fn map_uses(mut f: Front, mut c: Check, t: int, n: int) {
    for i in irange(0, 2) {
        mut count = 0
        if i == 0 { count = assoc_find(f, t, c.nm.d[CN_NEW()], c.us.got) } else { count = method_find(f, t, name_of_str(f.nm, "insert"), c.us.got) }
        if count == 1 {
            let d = c.us.got.d[0]
            let xt = c.us.got.d[1]
            if xt != 0 { ints_push(c.us.hid, d) ; ints_push(c.us.hid, xt) ; ints_push(c.us.hid, f.ast.at.d[n]) }
            use_decl(f, c, d, 0)
        }
    }
}

// Can a value of type h become Json by itself? Numbers, texts, bool, and what is made of them
fn json_ready(mut f: Front, h: int, depth: int) -> bool {
    let t = ty_head(f.ty, h)
    if t >= TY_BOOL() && t <= TY_STR() { return t != TY_CHAR() }
    // A structure that contains itself in many fields has more ways than time
    if depth == 0 { f.va.walk = 0 }
    f.va.walk += 1
    if depth > 8 || f.va.walk > 20000 { return true }
    if is_string(f, t) || is_json(f, t) { return true }
    let e = elem_of(f, t)
    if e != 0 { return json_ready(f, e, depth + 1) }
    let k = f.ty.kind.d[t]
    if k == K_TUPLE() {
        for i in irange(0, tl_len(f.ty, f.ty.a.d[t])) { if !json_ready(f, tl_at(f.ty, f.ty.a.d[t], i), depth + 1) { return false } }
        return true
    }
    if k == K_VAR() { return f.ty.vclass.d[f.ty.a.d[t]] != VC_ANY() }
    if k != K_NOM() { return false }
    if is_opt(f, t) { return json_ready(f, nom_arg(f, t, 0), depth + 1) }
    if is_res(f, t) { return false }
    if map_kind(f, t) == 1 { let kt = nom_arg(f, t, 0) ; return is_text(f, kt) && json_ready(f, nom_arg(f, t, 1), depth + 1) }
    let d = f.ty.a.d[t]
    if pkg_of(f, d) == 1 || f.de.kind.d[d] != D_STRUCT() { return false }
    sig(f, d)
    let pars = info(f, d, I_GENS())
    let first = info(f, d, I_FIELDS())
    for j in irange(0, info(f, d, I_NFIELDS())) {
        if !json_ready(f, ty_subst(f.ty, f.de.pool.d[first + j * FI_SIZE() + FI_TYPE()], pars, f.ty.b.d[t]), depth + 1) { return false }
    }
    return true
}

// The value of node n, type h, becomes Json: Json.from<h> is called
fn json_from(mut f: Front, mut c: Check, n: int, h: int, w: int) -> int {
    if !json_ready(f, h, 0) { return FIT_NO() }
    ints_close(f, h, 0)
    if assoc_find(f, w, c.nm.d[CN_FROM()], c.us.got) != 1 { return FIT_NO() }
    let d = c.us.got.d[0]
    let xt = c.us.got.d[1]
    if tl_len(f.ty, xt) != 1 { return FIT_NO() }
    unify(f, tl_at(f.ty, xt, 0), h)
    ints_push(c.us.hid, d)
    ints_push(c.us.hid, xt)
    ints_push(c.us.hid, f.ast.at.d[n])
    use_decl(f, c, d, 0)
    return CV_JSON()
}
