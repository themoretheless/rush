// An f-string or a constant text where a Template is wanted (spec 1.1, 9.3). It becomes the call that makes one:
//
//     Template(["started on ", ""], ["port"], [value_of(port)])
//
// and where a `fn() -> Template` is wanted, a closure around it: the values are computed when the function asks for them. Nothing
// behind the checker knows templates. A callee without a name (name 0) says in rf what it is.

fn is_template(f: Front, t: int) -> bool { return is_nom(f, t, f.lang.d[LANG_TEMPLATE()]) }

// n is an N_FSTR or N_STR and `want` is known: 0 = it stays a text, otherwise the type it has now
fn ck_template(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let w = want_inner(f, want)
    if is_template(f, w) {
        template_made(f, c, n, w)
        return ck_call(f, c, n, w)
    }
    let k = f.ty.kind.d[w]
    if k != K_FN() && k != K_DFN() { return 0 }
    if tl_len(f.ty, f.ty.a.d[w]) != 0 || !is_template(f, ty_head(f.ty, f.ty.b.d[w])) { return 0 }
    let x = node4(f.ast, f.ast.k.d[n], f.ast.at.d[n], f.ast.to.d[n], f.ast.a.d[n], f.ast.b.d[n], f.ast.c.d[n], f.ast.d.d[n])
    f.ast.k.d[n] = N_CLOSURE()
    f.ast.a.d[n] = 0
    f.ast.b.d[n] = 0
    f.ast.c.d[n] = x
    f.ast.d.d[n] = 0
    let t = ck_closure(f, c, n, w)
    let q = f.ast.d.d[n]
    ints_push(c.us.mp.quiet, q)
    if c.us.chnode.d[q - c.lo0] != 0 { msg_template_acts(f, c.us.chnode.d[q - c.lo0], q) }
    return t
}

// Node n does something in a value of the lazy text of closure q
fn msg_template_acts(mut f: Front, n: int, q: int) {
    let d = err_at(f, 606, n)
    say(f, "the values of this text are computed when the function asks for them, or never; they may not change anything")
    let made = f.lo.node.d[q]
    let x = lazy_value(f, f.ast.c.d[made], f.ast.at.d[n])
    if x == 0 { why_node(f, d, n) ; say(f, "compute it in a line of its own before") ; return }
    // let value = shout()   in front of the line, {value} in the text
    mut at = f.ast.at.d[made]
    while at > 0 && f.src.text.d[at - 1] != 10 { at -= 1 }
    let line = at
    while f.src.text.d[at] == 32 { at += 1 }
    let y = fix(f, d, at, at, 0)
    say(f, "let value = ")
    say_node(f, x)
    put(f.dg.text, 10)
    for i in irange(line, at) { put(f.dg.text, 32) }
    fix_also(f, f.ast.at.d[x], f.ast.to.d[x])
    say(f, "value")
    fix_title(f, y)
    say(f, "computed before the call")
}

// The value of the call Template(parts, names, values) that lies at this place, 0 = none
fn lazy_value(f: Front, call1: int, at: int) -> int {
    if f.ast.k.d[call1] != N_CALL() || list_len(f.ast, f.ast.b.d[call1]) != 3 { return 0 }
    let arr = f.ast.a.d[list_at(f.ast, f.ast.b.d[call1], 2)]
    if f.ast.k.d[arr] != N_ARRAY() { return 0 }
    let list = f.ast.a.d[arr]
    for i in irange(0, list_len(f.ast, list)) {
        let v = list_at(f.ast, list, i)
        if f.ast.at.d[v] <= at && f.ast.to.d[v] > at {
            // With a format the value lies one level deeper
            let x = f.ast.a.d[list_at(f.ast, f.ast.b.d[v], 0)]
            if f.ast.k.d[x] == N_FSTR() { return f.ast.a.d[list_at(f.ast, f.ast.a.d[x], 0)] }
            return x
        }
    }
    return 0
}

// A callee that is known already
fn callee_node(mut f: Front, n: int, ref: int) -> int {
    let g = node3(f.ast, N_NAME(), f.ast.at.d[n], f.ast.to.d[n], 0, 0, 0)
    f.ast.rf.d[g] = ref
    return g
}

fn text_node(mut f: Front, at: int, a: int, b: int) -> int {
    let lit = f.src.lits.n
    for i in irange(a, b) { put(f.src.lits, f.src.text.d[i]) }
    return node3(f.ast, N_STR(), at, at, lit, b - a, 0)
}

fn template_made(mut f: Front, mut c: Check, n: int, w: int) {
    let base = c.work.n
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    mut list = 0
    mut count = 0
    if f.ast.k.d[n] == N_FSTR() { list = f.ast.a.d[n] ; count = list_len(f.ast, list) }
    // Values first, then names, then the pieces of text: three runs of the same walk
    let values = part_list(f, c, list, count, 0, n)
    let names = part_list(f, c, list, count, 1, n)
    let parts = part_list(f, c, list, count, 2, n)
    c.work.n = base
    for i in irange(0, 3) {
        mut l = parts
        if i == 1 { l = names }
        if i == 2 { l = values }
        let arr = node3(f.ast, N_ARRAY(), at, to, l, 0, 0)
        let arg = node3(f.ast, N_ARG(), at, to, arr, 0, 0)
        ints_push(c.work, arg)
    }
    let args = list_of(f.ast, c.work, base)
    let g = callee_node(f, n, ref_make(RK_TYPE(), w))
    f.ast.k.d[n] = N_CALL()
    f.ast.a.d[n] = g
    f.ast.b.d[n] = args
    f.ast.c.d[n] = 0
}

fn part_list(mut f: Front, mut c: Check, list: int, count: int, what: int, n: int) -> int {
    let base = c.work.n
    // The piece of text in front of the next value; 0 = none yet
    mut piece = 0
    if count == 0 && f.ast.k.d[n] == N_STR() {
        if what == 2 { let whole = node3(f.ast, N_STR(), f.ast.at.d[n], f.ast.to.d[n], f.ast.a.d[n], f.ast.b.d[n], 0) ; ints_push(c.work, whole) }
        return list_of(f.ast, c.work, base)
    }
    for i in irange(0, count) {
        let p = list_at(f.ast, list, i)
        if f.ast.k.d[p] != N_FMT() {
            if piece != 0 { piece = texts_joined(f, piece, p) } else { piece = p }
        } else {
            let x = f.ast.a.d[p]
            if what == 0 { let v = value_node(f, c, p, x) ; ints_push(c.work, v) }
            if what == 1 { let m = text_node(f, f.ast.at.d[x], f.ast.at.d[x], f.ast.to.d[x]) ; ints_push(c.work, m) }
            if what == 2 {
                if piece == 0 { piece = text_node(f, f.ast.at.d[p], 0, 0) }
                let echo = echo_end(f, p)
                if echo > 0 { let shown = text_node(f, f.ast.at.d[p], f.ast.at.d[p] + 1, echo) ; piece = texts_joined(f, piece, shown) }
                ints_push(c.work, piece)
                piece = 0
            }
        }
    }
    if what == 2 {
        if piece == 0 { piece = text_node(f, f.ast.to.d[n], 0, 0) }
        ints_push(c.work, piece)
    }
    return list_of(f.ast, c.work, base)
}

fn texts_joined(mut f: Front, a: int, b: int) -> int {
    let at = f.src.lits.n
    for i in irange(0, 2) {
        mut x = a
        if i == 1 { x = b }
        let from = f.ast.a.d[x]
        for j in irange(0, f.ast.b.d[x]) { let ch = f.src.lits.d[from + j] ; put(f.src.lits, ch) }
    }
    return node3(f.ast, N_STR(), f.ast.at.d[a], f.ast.to.d[b], at, f.ast.b.d[a] + f.ast.b.d[b], 0)
}

// Position behind the = of {x=}, 0 = there is none
fn echo_end(f: Front, p: int) -> int {
    let r = f.ast.b.d[p]
    if r == 0 { return 0 }
    return f.ast.pool.d[r + F_ECHO()]
}
fn shown_in_format(f: Front, p: int) -> bool {
    let r = f.ast.b.d[p]
    if r == 0 { return false }
    for i in irange(0, F_SIZE()) { if i != F_ECHO() && f.ast.pool.d[r + i] != 0 { return true } }
    return false
}

// The value x of the piece p: a call whose function is chosen when the type of x is known; with a format it is the text made with it
fn value_node(mut f: Front, mut c: Check, p: int, x0: int) -> int {
    mut x = x0
    if shown_in_format(f, p) {
        let from = c.work.n
        // What {x=} shows in front of the value stands in the piece of text already
        let rec = rec_new(f.ast, F_SIZE())
        for i in irange(0, F_SIZE()) { let v = f.ast.pool.d[f.ast.b.d[p] + i] ; f.ast.pool.d[rec + i] = v }
        f.ast.pool.d[rec + F_ECHO()] = 0
        let q = node3(f.ast, N_FMT(), f.ast.at.d[p], f.ast.to.d[p], x0, rec, 0)
        ints_push(c.work, q)
        let one = list_of(f.ast, c.work, from)
        x = node3(f.ast, N_FSTR(), f.ast.at.d[p], f.ast.to.d[p], one, 0, 0)
    }
    let arg = node3(f.ast, N_ARG(), f.ast.at.d[x], f.ast.to.d[x], x, 0, 0)
    let g = callee_node(f, x, ref_make(RK_BUILTIN(), MB_VALUE()))
    let args = list_one(f.ast, arg)
    return node3(f.ast, N_CALL(), f.ast.at.d[x], f.ast.to.d[x], g, args, 0)
}

// A name of the library that the checker knows (CN_*)
fn library_fn(f: Front, c: Check, cn: int) -> int {
    let t = tab_first(f.ix.tab, KT_PACKAGE(1), c.nm.d[cn])
    if t < 0 { return 0 }
    return f.ix.tab.val.d[t]
}

// A call whose callee has no name: Template(…), or the function that makes a Value of the argument
fn call_known_ref(mut f: Front, mut c: Check, n: int, g: int, want: int) -> int {
    let r = f.ast.rf.d[g]
    if rk(r) == RK_TYPE() { return call_type(f, c, n, g, rnum(r), want) }
    if rk(r) == RK_DECL() { return call_ref(f, c, n, g, r, want) }
    let x = f.ast.a.d[list_at(f.ast, f.ast.b.d[n], 0)]
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    if t == TY_ERR() { return typed(f, c, n, t) }
    ints_close(f, t, 0)
    if f.ast.k.d[x] == N_NONE() { unify(f, t, nom1(f, LANG_OPTION(), TY_BOOL())) }
    let h = type_needed(f, c, t)
    let d = value_function(f, c, h, x)
    if d == 0 { return typed(f, c, n, TY_ERR()) }
    f.ast.rf.d[g] = ref_make(RK_DECL(), d)
    c.us.early = x
    return call_ref(f, c, n, g, f.ast.rf.d[g], want)
}

fn value_function(mut f: Front, c: Check, h: int, x: int) -> int {
    if var_class(f, h) > VC_ANY() { return library_fn(f, c, CN_VALUE_OF()) }
    if part_of_run(f, h) == TY_U8() && !is_text(f, h) { return library_fn(f, c, CN_VALUE_BYTES()) }
    let tr = library_fn(f, c, CN_TOVALUE())
    f.ix.at = f.ast.at.d[x]
    if tr != 0 { if impl_get(f, ty_make(f.ty, K_TRAIT(), tr, 0), h) != 0 { return library_fn(f, c, CN_VALUE_OF()) } }
    // What prints itself is a text, everything else Json
    let own = f.ty.kind.d[h] == K_NOM() && elem_of(f, h) == 0 && map_kind(f, h) == 0
    if own && impl_get(f, ty_make(f.ty, K_TRAIT(), f.lang.d[LANG_SHOW()], 0), h) > 0 { return library_fn(f, c, CN_VALUE_SHOWN()) }
    let j = library_fn(f, c, CN_VALUE_JSON())
    if j != 0 { return j }
    return library_fn(f, c, CN_VALUE_SHOWN())
}
