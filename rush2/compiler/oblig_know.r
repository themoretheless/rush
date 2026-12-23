// Methods of the library whose meaning the walk knows by their names (oblig.r).
//
// A contract with `forall` would say the same, but the prover knows writes to runs, parts of runs and one more element directly, and needs no
// instance of a statement for them. Only functions of the library count, and what is said here is what spec 9.3 says about them. A name that is
// not in the list is a call like any other: its body is walked or its contract counts.

fn KN_LEN() -> int { return 1 }
fn KN_IS_EMPTY() -> int { return 2 }
fn KN_PUSH() -> int { return 3 }
fn KN_POP() -> int { return 4 }
fn KN_CLEAR() -> int { return 5 }
fn KN_TRUNCATE() -> int { return 6 }
fn KN_SWAP() -> int { return 7 }
fn KN_FIRST() -> int { return 8 }
fn KN_LAST() -> int { return 9 }
fn KN_GET() -> int { return 10 }
fn KN_INSERT() -> int { return 11 }
fn KN_REMOVE() -> int { return 12 }
fn KN_SWAP_REMOVE() -> int { return 13 }
fn KN_EXTEND() -> int { return 14 }
fn KN_RESIZE() -> int { return 15 }
fn KN_RESERVE() -> int { return 16 }
fn KN_FILL() -> int { return 17 }
fn KN_REVERSE() -> int { return 18 }
fn KN_ROTATE() -> int { return 19 }
fn KN_COPY_FROM() -> int { return 20 }
fn KN_SORT() -> int { return 21 }
fn KN_SORT_BY() -> int { return 22 }
fn KN_CONTAINS() -> int { return 23 }
fn KN_FIND() -> int { return 24 }
fn KN_SEARCH() -> int { return 25 }     // lower_bound upper_bound partition_point
fn KN_SPLIT() -> int { return 26 }
fn KN_IS_SORTED() -> int { return 27 }
fn KN_SAME() -> int { return 28 }       // collect: the same elements in new memory
fn KN_BYTES() -> int { return 29 }
fn KN_BYTE() -> int { return 30 }
fn KN_TRIM() -> int { return 31 }
fn KN_STARTS() -> int { return 32 }
fn KN_MIN() -> int { return 33 }
fn KN_MAX() -> int { return 34 }
fn KN_CLAMP() -> int { return 35 }
fn KN_ABS() -> int { return 36 }
fn KN_CAPACITY() -> int { return 37 }
fn KN_POSITION() -> int { return 38 }
fn KN_SUM() -> int { return 39 }
fn KN_ALL() -> int { return 40 }
fn KN_ANY() -> int { return 41 }

fn know_add(mut f: Front, mut o: Ob, name: str, k: int) {
    let n = name_of_str(f.nm, name)
    while o.sm.nw.n <= n { ints_push(o.sm.nw, 0) }
    o.sm.nw.d[n] = k
}

fn know_names(mut f: Front, mut o: Ob) {
    ints_push(o.sm.nw, 0)
    know_add(f, o, "len", KN_LEN()) ; know_add(f, o, "is_empty", KN_IS_EMPTY()) ; know_add(f, o, "push", KN_PUSH()) ; know_add(f, o, "pop", KN_POP())
    know_add(f, o, "clear", KN_CLEAR()) ; know_add(f, o, "truncate", KN_TRUNCATE()) ; know_add(f, o, "swap", KN_SWAP()) ; know_add(f, o, "first", KN_FIRST())
    know_add(f, o, "last", KN_LAST()) ; know_add(f, o, "get", KN_GET()) ; know_add(f, o, "insert", KN_INSERT()) ; know_add(f, o, "remove", KN_REMOVE())
    know_add(f, o, "swap_remove", KN_SWAP_REMOVE()) ; know_add(f, o, "extend", KN_EXTEND()) ; know_add(f, o, "resize", KN_RESIZE()) ; know_add(f, o, "reserve", KN_RESERVE())
    know_add(f, o, "fill", KN_FILL()) ; know_add(f, o, "reverse", KN_REVERSE()) ; know_add(f, o, "rotate_left", KN_ROTATE()) ; know_add(f, o, "rotate_right", KN_ROTATE()) ; know_add(f, o, "copy_from", KN_COPY_FROM())
    know_add(f, o, "sort", KN_SORT()) ; know_add(f, o, "sort_by", KN_SORT_BY()) ; know_add(f, o, "sort_by_key", KN_SORT_BY()) ; know_add(f, o, "contains", KN_CONTAINS())
    know_add(f, o, "find", KN_FIND()) ; know_add(f, o, "rfind", KN_POSITION()) ; know_add(f, o, "position", KN_POSITION()) ; know_add(f, o, "lower_bound", KN_SEARCH())
    know_add(f, o, "upper_bound", KN_SEARCH()) ; know_add(f, o, "partition_point", KN_SEARCH()) ; know_add(f, o, "split_at", KN_SPLIT()) ; know_add(f, o, "is_sorted", KN_IS_SORTED())
    know_add(f, o, "collect", KN_SAME()) ; know_add(f, o, "bytes", KN_BYTES()) ; know_add(f, o, "byte_at", KN_BYTE())
    know_add(f, o, "trim", KN_TRIM()) ; know_add(f, o, "trim_start", KN_TRIM()) ; know_add(f, o, "trim_end", KN_TRIM()) ; know_add(f, o, "starts_with", KN_STARTS())
    know_add(f, o, "ends_with", KN_STARTS()) ; know_add(f, o, "min", KN_MIN()) ; know_add(f, o, "max", KN_MAX()) ; know_add(f, o, "clamp", KN_CLAMP())
    know_add(f, o, "abs", KN_ABS()) ; know_add(f, o, "with_capacity", KN_CAPACITY()) ; know_add(f, o, "all", KN_ALL()) ; know_add(f, o, "any", KN_ANY())
}

fn know_of(mut f: Front, mut o: Ob, d: int) -> int {
    if o.sm.nw.n == 0 { know_names(f, o) }
    let n = f.de.name.d[d]
    if n >= o.sm.nw.n { return 0 }
    return o.sm.nw.d[n]
}

// The value of the call of d with the arguments o.av[base ..], -1 = the walk does not know this function by name
fn ob_known(mut f: Front, mut o: Ob, n: int, d: int, xt: int, base: int, np: int, ty: int) -> int {
    let k = know_of(f, o, d)
    if k == 0 || np == 0 || pkg_of(f, d) != 1 { return 0 - 1 }
    let a = max2(o.av.d[base], 0)
    if k == KN_SWAP() && np == 2 { return ob_known_exchange(f, o, base) }
    if k == KN_ALL() || k == KN_ANY() {
        // In a clause it is the statement; in code the walk looks at every check in the closure first (ob_all_said)
        if np != 2 || o.x.cl == 0 { return 0 - 1 }
        let says = ob_all_formula(f, o, n, k, a, max2(o.av.d[base + 1], 0))
        return if says == 0 { 0 - 1 } else { ob_bool(o, says) }
    }
    let pl = ob_alias_place(o, a)
    let x = if pl != 0 { ob_load(f, o, pl) } else { a }
    if k == KN_CAPACITY() && ob_shape(f, o, ty) == SH_RUN() { return ob_list(o, o.wk.n, ty) }
    if x == 0 { return 0 - 1 }
    let s = ob_shape(f, o, o.v.ty.d[x])
    if k == KN_CONTAINS() || k == KN_FIND() || k == KN_IS_SORTED() || k == KN_SORT() || (k >= KN_MIN() && k <= KN_CLAMP()) {
        if ob_own_order(f, o, if s == SH_RUN() { ob_elem(f, o, o.v.ty.d[x]) } else { o.v.ty.d[x] }) { return 0 - 1 }
    }
    if s == SH_INT() && k >= KN_MIN() && k <= KN_ABS() { return ob_known_number(f, o, k, x, base, np, ty) }
    if s == SH_FLOAT() && k >= KN_MIN() && k <= KN_ABS() { return ob_known_float(f, o, k, x, base, np, ty) }
    if k == KN_SAME() && s != SH_RUN() { return ob_known_collect(f, o, n, xt, x, ty) }
    if s != SH_RUN() { return 0 - 1 }
    let b = if np > 1 { ob_plain(f, o, max2(o.av.d[base + 1], 0)) } else { 0 }
    if pl != 0 { return ob_known_change(f, o, k, x, pl, b, base, ty) }
    return ob_known_look(f, o, k, x, b, base, ty)
}

// swap(mut a, mut b)
fn ob_known_exchange(mut f: Front, mut o: Ob, base: int) -> int {
    let p = ob_alias_place(o, max2(o.av.d[base], 0))
    let q = ob_alias_place(o, max2(o.av.d[base + 1], 0))
    if p == 0 || q == 0 { return 0 - 1 }
    let x = ob_load(f, o, p)
    let y = ob_load(f, o, q)
    ob_save(f, o, p, y)
    ob_save(f, o, q, x)
    return ob_unit(o)
}

fn ob_known_number(mut f: Front, mut o: Ob, k: int, x: int, base: int, np: int, ty: int) -> int {
    if ob_shape(f, o, ty) != SH_INT() { return 0 - 1 }
    let a = ob_term(f, o, x)
    if k == KN_ABS() { return ob_int(o, t_abs(o.p, a), ty) }
    if np < 2 { return 0 - 1 }
    let y = ob_plain(f, o, max2(o.av.d[base + 1], 0))
    if y == 0 { return 0 - 1 }
    if ob_shape(f, o, o.v.ty.d[y]) != SH_INT() { return 0 - 1 }
    let b = ob_term(f, o, y)
    if k == KN_MIN() { return ob_int(o, t_min(o.p, a, b), ty) }
    if k == KN_MAX() { return ob_int(o, t_max(o.p, a, b), ty) }
    if np < 3 { return 0 - 1 }
    let z = ob_plain(f, o, max2(o.av.d[base + 2], 0))
    if z == 0 { return 0 - 1 }
    if ob_shape(f, o, o.v.ty.d[z]) != SH_INT() { return 0 - 1 }
    // The library wants lo <= hi, so the order of the two steps does not matter
    return ob_int(o, t_max(o.p, b, t_min(o.p, ob_term(f, o, z), a)), ty)
}

fn ob_known_float(mut f: Front, mut o: Ob, k: int, x: int, base: int, np: int, ty: int) -> int {
    if k == KN_ABS() { return ob_val(o, VK_FOP(), FO_CALL() + B_FABS(), x, 0, ty) }
    if np < 2 { return 0 - 1 }
    let y = ob_plain(f, o, max2(o.av.d[base + 1], 0))
    if y == 0 { return 0 - 1 }
    if o.v.ty.d[y] != o.v.ty.d[x] { return 0 - 1 }
    if k == KN_MIN() { return ob_val(o, VK_FOP(), FO_CALL() + B_FMIN(), x, y, ty) }
    if k == KN_MAX() { return ob_val(o, VK_FOP(), FO_CALL() + B_FMAX(), x, y, ty) }
    if np < 3 { return 0 - 1 }
    let z = ob_plain(f, o, max2(o.av.d[base + 2], 0))
    if z == 0 { return 0 - 1 }
    if o.v.ty.d[z] != o.v.ty.d[x] { return 0 - 1 }
    return ob_val(o, VK_FOP(), FO_CALL() + B_FMAX(), ob_val(o, VK_FOP(), FO_CALL() + B_FMIN(), x, z, ty), y, ty)
}

// An option that is Some(v) exactly when c holds
fn ob_option(mut f: Front, mut o: Ob, ty: int, c: int, v: int) -> int {
    let r = ob_make(f, o, ty, 0)
    ob_put(o, r, 0, ob_int(o, t_truth(o.p, c), ob_tag_ty(f, ty)))
    ob_put(o, r, ob_variant_at(f, o, ty, 1), v)
    return r
}

fn ob_is_option(mut f: Front, mut o: Ob, ty: int) -> bool { return ob_good(f, ty) == 1 && ob_shape(f, o, ty) == SH_ENUM() }

// The function `name` of Iter for the chain x, with one more argument when arg != 0
fn ob_chain_ask(mut f: Front, mut o: Ob, n: int, args: int, name: str, x: int, arg: int, ty: int) -> int {
    let d = ob_trait_fn(f, f.lang.d[LANG_ITER()], name_of_str(f.nm, name))
    if d == 0 { return 0 }
    let base = o.av.n
    if info(f, d, I_NPAR()) > 0 { ints_push(o.av, x) }
    if arg != 0 { ints_push(o.av, arg) }
    let r = ob_apply(f, o, n, d, args, base, ty)
    o.av.n = base
    return r
}

// collect() of the chain x: as many elements as it has positions when none of them is empty (List.gather in std/core/list.rush)
fn ob_known_collect(mut f: Front, mut o: Ob, n: int, xt: int, x: int, ty: int) -> int {
    if ob_shape(f, o, ty) != SH_RUN() || o.x.cl != 0 || o.x.nq > 0 || tl_len(f.ty, xt) < 2 { return 0 - 1 }
    let e = ob_elem(f, o, ty)
    if ob_is_text(f, ty) || e != ty_head(f.ty, tl_at(f.ty, xt, 1)) { return 0 - 1 }
    let from = o.tmp2.n
    ints_push(o.tmp2, ty_head(f.ty, tl_at(f.ty, xt, 0)))
    ints_push(o.tmp2, e)
    let args = tl_of(f.ty, o.tmp2, from)
    let kind = ob_chain_ask(f, o, n, args, "places", x, 0, TY_INT())
    if o.x.dead != 0 || kind == 0 { return 0 - 1 }
    let two = ob_term(f, o, kind) == t_int(o.p, 2)
    if !two && ob_term(f, o, kind) != t_int(o.p, 1) { return 0 - 1 }
    let room = ob_chain_ask(f, o, n, args, "room", x, 0, TY_INT())
    if o.x.dead != 0 || room == 0 { return 0 - 1 }
    let size = ob_term(f, o, room)
    let zero = t_int(o.p, 0)
    let i = t_idx(o.p, 0)
    let what = if two && ob_shape(f, o, e) == SH_INT() { ob_chain_at(f, o, n, args, x, size, i) } else { 0 }
    // Its functions run for one element after the other, as in a loop over it
    let d = ob_trait_fn(f, f.lang.d[LANG_ITER()], name_of_str(f.nm, "for_each"))
    if d == 0 { return 0 - 1 }
    if ob_holds_fn(f, o, o.v.ty.d[x]) {
        ob_chain_ask(f, o, n, args, "for_each", x, ob_fresh(o, ty_head(f.ty, f.lo.ty.d[info(f, d, I_LOCALS()) + 1]), 0), TY_UNIT())
        if o.x.dead != 0 { return 0 }
    }
    let r = ob_fresh(o, ty, ob_name(o, NK_RESULT(), n, 0))
    if two {
        ob_fact(o, f_le(o.p, zero, size))
        o.v.ln.d[r] = size
        if what != 0 { ob_fact(o, f_all(o.p, i, zero, size, ob_eq(o, ob_term(f, o, ob_at(f, o, r, i)), what))) }
    } else { ob_fact(o, f_le(o.p, ob_len(f, o, r), t_max(o.p, size, zero))) }
    return r
}

// The element of the chain at any position i below size as a term, when its functions only compute; 0 = that is not known
fn ob_chain_at(mut f: Front, mut o: Ob, n: int, args: int, x: int, size: int, i: int) -> int {
    let d = ob_trait_fn(f, f.lang.d[LANG_ITER()], name_of_str(f.nm, "pick"))
    if d == 0 || o.x.nodes <= 0 { return 0 }
    // Functions that change variables from around give another element each time
    ob_scan_begin(o)
    ob_scan_value(f, o, x)
    for j in irange(0, o.lp.s.slot.n) { if o.lp.s.slot.d[j] < 0 || !ob_scan_own(o, o.lp.s.slot.d[j]) { return 0 } }
    let mark = o.jn.n
    let here = o.x.here
    let quiet = o.x.quiet
    let names = o.nk.n
    let u = t_var(o.p, ob_name(o, 0, 0, 0), 0, 0)
    ob_fact(o, f_and(o.p, f_le(o.p, t_int(o.p, 0), u), f_lt(o.p, u, size)))
    o.x.quiet = 1
    let v = ob_chain_ask(f, o, n, args, "pick", x, ob_int(o, u, TY_INT()), ty_head(f.ty, info(f, d, I_RESULT())))
    o.x.quiet = quiet
    mut t = 0
    if v != 0 && o.x.dead == 0 {
        let k = if ob_shape(f, o, o.v.ty.d[v]) == SH_ENUM() { ob_variant_at(f, o, o.v.ty.d[v], 1) } else { 0 }
        let w = if k > 0 { ob_part(f, o, v, k) } else { 0 }
        if w != 0 { if ob_shape(f, o, o.v.ty.d[w]) == SH_INT() { t = ob_term(f, o, w) } }
    }
    o.x.dead = 0
    ob_undo(o, mark)
    ob_goto(o, here)
    if t == 0 { return 0 }
    o.sm.dv.fuel = 300
    return ob_in_place(o, t, u, i, names)
}

// ---- methods that look at the run x ------------------------------------------------------------------------------------------
fn ob_known_look(mut f: Front, mut o: Ob, k: int, x: int, b: int, base: int, ty: int) -> int {
    let n = ob_len(f, o, x)
    let zero = t_int(o.p, 0)
    let one = t_int(o.p, 1)
    let text = ob_is_text(f, o.v.ty.d[x])
    let e = ob_elem(f, o, o.v.ty.d[x])
    if k == KN_LEN() { return ob_int(o, n, TY_INT()) }
    if k == KN_IS_EMPTY() { return ob_bool(o, ob_eq(o, n, zero)) }
    if k == KN_SAME() || (k == KN_BYTES() && text) {
        if ob_shape(f, o, ty) != SH_RUN() { return 0 - 1 }
        if ob_elem(f, o, ty) != e { return 0 - 1 }
        return ob_cut(f, o, x, zero, n, ty)
    }
    if !text && ob_is_option(f, o, ty) && (k == KN_FIRST() || k == KN_LAST() || k == KN_GET()) {
        if ob_part_ty(f, o, ty, 1) != e { return 0 - 1 }
        if k == KN_FIRST() { return ob_option(f, o, ty, f_lt(o.p, zero, n), ob_at(f, o, x, zero)) }
        if k == KN_LAST() { return ob_option(f, o, ty, f_lt(o.p, zero, n), ob_at(f, o, x, t_sub(o.p, n, one))) }
        if b == 0 { return 0 - 1 }
        if o.v.ty.d[b] != TY_INT() { return 0 - 1 }
        let i = ob_term(f, o, b)
        return ob_option(f, o, ty, ob_in_range(o, i, n), ob_at(f, o, x, i))
    }
    if k == KN_BYTE() && text && b != 0 {
        if o.v.ty.d[b] != TY_INT() { return 0 - 1 }
        return ob_at(f, o, x, ob_term(f, o, b))
    }
    if k == KN_SEARCH() && !text && ty == TY_INT() { if b != 0 { ob_escape(f, o, b) } ; return ob_between_new(f, o, zero, n) }
    if k == KN_IS_SORTED() && ob_shape(f, o, e) == SH_INT() && o.x.nq < 3 { return ob_bool(o, ob_ordered(f, o, x)) }
    // In a clause it is the statement itself, as if it had been written with `exists`
    if k == KN_CONTAINS() && b != 0 && !text && o.x.nq < 3 { return ob_known_contains(f, o, x, b, e, ty) }
    if o.x.nq > 0 || o.x.cl != 0 { return 0 - 1 }
    if (k == KN_FIND() || k == KN_POSITION()) && ob_is_option(f, o, ty) {
        if ob_part_ty(f, o, ty, 1) != TY_INT() { return 0 - 1 }
        return ob_known_find(f, o, k, x, b, e, ty)
    }
    if k == KN_TRIM() && text && b == 0 {
        // Some part of the text
        let from = ob_between_new(f, o, zero, n)
        let to = ob_between_new(f, o, zero, n)
        let q = ob_term(f, o, from)
        ob_fact(o, f_le(o.p, q, ob_term(f, o, to)))
        return ob_cut(f, o, x, q, t_sub(o.p, ob_term(f, o, to), q), ty)
    }
    if k == KN_STARTS() && b != 0 && ty == TY_BOOL() {
        if ob_shape(f, o, o.v.ty.d[b]) != SH_RUN() { return 0 - 1 }
        let r = ob_maybe(o)
        ob_fact(o, f_implies(o.p, r, f_le(o.p, ob_len(f, o, b), n)))
        return ob_bool(o, r)
    }
    if k == KN_SPLIT() && !text && b != 0 { return ob_known_split(f, o, x, 0, b, ty) }
    return 0 - 1
}

// Some number between two others
fn ob_between_new(mut f: Front, mut o: Ob, lo: int, hi: int) -> int {
    let r = ob_fresh(o, TY_INT(), 0)
    let t = ob_term(f, o, r)
    if o.x.nq == 0 && o.x.cl == 0 { ob_fact(o, f_and(o.p, f_le(o.p, lo, t), f_le(o.p, t, hi))) }
    return r
}

// Every element is at most as great as every later one
fn ob_ordered(mut f: Front, mut o: Ob, x: int) -> int {
    let zero = t_int(o.p, 0)
    let n = ob_len(f, o, x)
    let i = t_idx(o.p, 0)
    let j = t_idx(o.p, 0)
    let a = ob_term(f, o, ob_at(f, o, x, i))
    let b = ob_term(f, o, ob_at(f, o, x, j))
    return f_all(o.p, i, zero, n, f_all(o.p, j, i, n, f_le(o.p, a, b)))
}

fn ob_known_contains(mut f: Front, mut o: Ob, x: int, b: int, e: int, ty: int) -> int {
    if ty != TY_BOOL() || o.v.ty.d[b] != e || ob_shape(f, o, e) != SH_INT() { return 0 - 1 }
    let i = t_idx(o.p, 0)
    let t = ob_term(f, o, b)
    return ob_bool(o, f_any(o.p, i, t_int(o.p, 0), ob_len(f, o, x), ob_eq(o, ob_term(f, o, ob_at(f, o, x, i)), t)))
}

// all and any of a run or range whose closure only computes, as the same statement with forall and exists; 0 = that cannot be said
fn ob_all_formula(mut f: Front, mut o: Ob, n: int, k: int, a: int, g: int) -> int {
    if a <= 0 || g <= 0 || o.x.nq > 2 || o.x.calls > 20 { return 0 }
    if o.v.k.d[g] != VK_FN() || ob_running(o, g) { return 0 }
    let c = ob_plain(f, o, a)
    if c == 0 { return 0 }
    // Cursor(from, i: 0): nothing is taken yet
    let t = o.v.ty.d[c]
    if f.ty.kind.d[t] != K_NOM() || ob_shape(f, o, t) != SH_PARTS() { return 0 }
    if f.ty.a.d[t] != f.lang.d[LANG_CURSOR()] || ob_nparts(f, o, t) != 2 { return 0 }
    let zero = t_int(o.p, 0)
    let taken = ob_part(f, o, c, 1)
    if taken == 0 { return 0 }
    if ob_term(f, o, taken) != zero { return 0 }
    let run = ob_plain(f, o, ob_part(f, o, c, 0))
    if run == 0 { return 0 }
    let rt = o.v.ty.d[run]
    let ranges = f.ty.kind.d[rt] == K_NOM() && f.ty.a.d[rt] == f.lang.d[LANG_RANGE()]
    if !ranges && (ob_shape(f, o, rt) != SH_RUN() || ob_is_text(f, rt)) { return 0 }
    // What it changes around it no statement can say
    ob_scan_begin(o)
    ob_scan_value(f, o, g)
    for j in irange(0, o.lp.s.slot.n) { if o.lp.s.slot.d[j] < 0 || !ob_scan_own(o, o.lp.s.slot.d[j]) { return 0 } }
    mut from = zero
    mut to = zero
    if ranges { from = ob_term(f, o, ob_part(f, o, run, 0)) ; to = ob_term(f, o, ob_part(f, o, run, 1)) } else { to = ob_len(f, o, run) }
    let i = t_idx(o.p, 0)
    let e = if ranges { ob_int(o, i, TY_INT()) } else { ob_at(f, o, run, i) }
    let q = ob_quant_open(o)
    let base = o.av.n
    ints_push(o.av, e)
    let r = ob_call_closure(f, o, g, base, 1, TY_BOOL())
    o.av.n = base
    let body = if r == 0 { ob_maybe(o) } else { ob_truth(f, o, r) }
    if r == 0 { o.x.bad = 1 }
    return ob_quant_close(o, q, k == KN_ANY(), i, from, to, body)
}

// Behind a call of all or any in code: its result r is that statement
fn ob_all_said(mut f: Front, mut o: Ob, n: int, d: int, base: int, r: int) {
    if r <= 0 || o.x.cl != 0 || o.x.nq != 0 || o.x.dead != 0 || o.sm.lean != 0 || pkg_of(f, d) != 1 || info(f, d, I_NPAR()) != 2 { return }
    let k = know_of(f, o, d)
    if k != KN_ALL() && k != KN_ANY() { return }
    let def = o.x.def
    let qd = o.k.qd
    o.x.def = f_true(o.p)
    o.k.qd = f_true(o.p)
    let says = ob_all_formula(f, o, n, k, max2(o.av.d[base], 0), max2(o.av.d[base + 1], 0))
    // Only when every element can be computed: the call may have stopped before one that cannot
    let clean = o.k.qd == f_true(o.p) && o.x.def == f_true(o.p)
    o.x.def = def
    o.k.qd = qd
    if says != 0 && clean { let t = ob_truth(f, o, r) ; ob_fact(o, f_iff(o.p, t, says)) }
}

// Some(i): a position of the run
fn ob_known_find(mut f: Front, mut o: Ob, k: int, x: int, b: int, e: int, ty: int) -> int {
    let n = ob_len(f, o, x)
    let zero = t_int(o.p, 0)
    let found = ob_maybe(o)
    let at = ob_fresh(o, TY_INT(), 0)
    let i = ob_term(f, o, at)
    if b != 0 { ob_escape(f, o, b) }
    ob_fact(o, f_implies(o.p, found, f_and(o.p, f_le(o.p, zero, i), if ob_is_text(f, o.v.ty.d[x]) { f_le(o.p, i, n) } else { f_lt(o.p, i, n) })))
    if k == KN_FIND() && b != 0 && !ob_is_text(f, o.v.ty.d[x]) {
        if o.v.ty.d[b] == e && ob_shape(f, o, e) == SH_INT() {
            let t = ob_term(f, o, b)
            ob_fact(o, f_implies(o.p, found, ob_eq(o, ob_term(f, o, ob_at(f, o, x, i)), t)))
            let j = t_idx(o.p, 0)
            let last = ob_term_if(o, found, i, n)
            ob_fact(o, f_all(o.p, j, zero, last, f_ne(o.p, ob_term(f, o, ob_at(f, o, x, j)), t)))
        }
    }
    return ob_option(f, o, ty, found, at)
}

// xs.split(k): the first k elements and the others; the call ends the task when there are not that many
fn ob_known_split(mut f: Front, mut o: Ob, x: int, pl: int, b: int, ty: int) -> int {
    if ob_shape(f, o, ty) != SH_PARTS() || o.v.ty.d[b] != TY_INT() { return 0 - 1 }
    if ob_nparts(f, o, ty) != 2 { return 0 - 1 }
    if ob_shape(f, o, ob_part_ty(f, o, ty, 0)) != SH_RUN() || ob_shape(f, o, ob_part_ty(f, o, ty, 1)) != SH_RUN() { return 0 - 1 }
    let n = ob_len(f, o, x)
    let zero = t_int(o.p, 0)
    let i = ob_term(f, o, b)
    if o.x.cl == 0 && o.x.nq == 0 { ob_fact(o, f_and(o.p, f_le(o.p, zero, i), f_le(o.p, i, n))) }
    let r = ob_make(f, o, ty, 0)
    if pl == 0 {
        ob_put(o, r, 0, ob_cut(f, o, x, zero, i, ob_part_ty(f, o, ty, 0)))
        ob_put(o, r, 1, ob_cut(f, o, x, i, t_sub(o.p, n, i), ob_part_ty(f, o, ty, 1)))
        return r
    }
    ob_put(o, r, 0, ob_alias(o, ob_place(o, PL_CUT(), pl, zero, i, ob_part_ty(f, o, ty, 0))))
    ob_put(o, r, 1, ob_alias(o, ob_place(o, PL_CUT(), pl, i, t_sub(o.p, n, i), ob_part_ty(f, o, ty, 1))))
    return r
}

// ---- methods that change the run x at the place pl ----------------------------------------------------------------------------------
fn ob_known_change(mut f: Front, mut o: Ob, k: int, x: int, pl: int, b: int, base: int, ty: int) -> int {
    let n = ob_len(f, o, x)
    let zero = t_int(o.p, 0)
    let one = t_int(o.p, 1)
    let e = ob_elem(f, o, o.v.ty.d[x])
    let text = ob_is_text(f, o.v.ty.d[x])
    if o.x.cl != 0 { return 0 - 1 }
    if k == KN_PUSH() && b != 0 {
        if text || o.v.ty.d[b] != e { return 0 - 1 }
        ob_save(f, o, pl, ob_push(f, o, x, b))
        return ob_unit(o)
    }
    if k == KN_POP() && !text && ob_is_option(f, o, ty) {
        let some = f_lt(o.p, zero, n)
        let r = ob_option(f, o, ty, some, ob_at(f, o, x, t_sub(o.p, n, one)))
        ob_save(f, o, pl, ob_cut(f, o, x, zero, t_sub(o.p, n, t_truth(o.p, some)), 0))
        return r
    }
    if k == KN_CLEAR() { ob_save(f, o, pl, ob_list(o, o.wk.n, o.v.ty.d[x])) ; return ob_unit(o) }
    if k == KN_TRUNCATE() && b != 0 && !text {
        if o.v.ty.d[b] != TY_INT() { return 0 - 1 }
        ob_save(f, o, pl, ob_cut(f, o, x, zero, t_max(o.p, zero, t_min(o.p, n, ob_term(f, o, b))), 0))
        return ob_unit(o)
    }
    if k == KN_RESERVE() { return ob_unit(o) }
    if k == KN_SWAP() && b != 0 && !text {
        let c = ob_plain(f, o, max2(o.av.d[base + 2], 0))
        if c == 0 || o.v.ty.d[b] != TY_INT() { return 0 - 1 }
        let i = ob_term(f, o, b)
        let j = ob_term(f, o, c)
        ob_fact(o, f_and(o.p, ob_in_range(o, i, n), ob_in_range(o, j, n)))
        let vi = ob_at(f, o, x, i)
        let vj = ob_at(f, o, x, j)
        ob_save(f, o, pl, ob_store(f, o, ob_store(f, o, x, i, vj), j, vi))
        return ob_unit(o)
    }
    if k == KN_SWAP_REMOVE() && b != 0 && !text {
        if o.v.ty.d[b] != TY_INT() { return 0 - 1 }
        let i = ob_term(f, o, b)
        ob_fact(o, ob_in_range(o, i, n))
        let last = t_sub(o.p, n, one)
        let r = ob_at(f, o, x, i)
        ob_save(f, o, pl, ob_cut(f, o, ob_store(f, o, x, i, ob_at(f, o, x, last)), zero, last, 0))
        return r
    }
    if k == KN_SPLIT() && b != 0 && !text { return ob_known_split(f, o, x, pl, b, ty) }
    if k == KN_FILL() && b != 0 {
        if o.v.ty.d[b] != e { return 0 - 1 }
        ob_escape(f, o, b)
        let r = ob_val(o, VK_FILL(), b, n, 0, o.v.ty.d[x])
        o.v.ln.d[r] = n
        ob_save(f, o, pl, r)
        return ob_unit(o)
    }
    if k == KN_COPY_FROM() && b != 0 {
        if ob_shape(f, o, o.v.ty.d[b]) != SH_RUN() { return 0 - 1 }
        if ob_elem(f, o, o.v.ty.d[b]) != e { return 0 - 1 }
        ob_fact(o, ob_eq(o, n, ob_len(f, o, b)))
        ob_save(f, o, pl, ob_cut(f, o, b, zero, n, o.v.ty.d[x]))
        return ob_unit(o)
    }
    return ob_known_rebuild(f, o, k, x, pl, b, base, ty)
}

// New contents of which something is known: its length, for runs of numbers also where the elements come from
fn ob_known_rebuild(mut f: Front, mut o: Ob, k: int, x: int, pl: int, b: int, base: int, ty: int) -> int {
    let n = ob_len(f, o, x)
    let zero = t_int(o.p, 0)
    let one = t_int(o.p, 1)
    let e = ob_elem(f, o, o.v.ty.d[x])
    if ob_is_text(f, o.v.ty.d[x]) || o.x.nq > 0 { return 0 - 1 }
    let r = ob_fresh(o, o.v.ty.d[x], 0)
    if k == KN_INSERT() || k == KN_REMOVE() {
        let c = if k == KN_INSERT() { ob_plain(f, o, max2(o.av.d[base + 2], 0)) } else { b }
        if b == 0 || c == 0 { return 0 - 1 }
        if o.v.ty.d[b] != TY_INT() { return 0 - 1 }
        let i = ob_term(f, o, b)
        if k == KN_INSERT() {
            if o.v.ty.d[c] != e { return 0 - 1 }
            ob_escape(f, o, c)
            ob_fact(o, f_and(o.p, f_le(o.p, zero, i), f_le(o.p, i, n)))
            o.v.ln.d[r] = t_add(o.p, n, one)
            ob_copies(f, o, r, x, zero, i, zero)
            ob_copies(f, o, r, x, t_add(o.p, i, one), t_add(o.p, n, one), t_int(o.p, 0 - 1))
            if ob_is_leaf_run(f, o, o.v.ty.d[x]) { ob_fact(o, ob_eq(o, ob_term(f, o, ob_at(f, o, r, i)), ob_term(f, o, c))) }
            ob_save(f, o, pl, r)
            return ob_unit(o)
        }
        ob_fact(o, ob_in_range(o, i, n))
        o.v.ln.d[r] = t_sub(o.p, n, one)
        ob_copies(f, o, r, x, zero, i, zero)
        ob_copies(f, o, r, x, i, t_sub(o.p, n, one), one)
        let gone = ob_at(f, o, x, i)
        ob_save(f, o, pl, r)
        return gone
    }
    if k == KN_EXTEND() && b != 0 {
        ob_escape(f, o, b)
        ob_copies(f, o, r, x, zero, n, zero)
        if ob_shape(f, o, o.v.ty.d[b]) == SH_RUN() {
            let grown = t_add(o.p, n, ob_len(f, o, b))
            o.v.ln.d[r] = grown
            if ob_elem(f, o, o.v.ty.d[b]) == e { ob_copies(f, o, r, b, n, o.v.ln.d[r], t_neg(o.p, n)) }
        } else { ob_fact(o, f_le(o.p, n, ob_len(f, o, r))) }
        ob_save(f, o, pl, r)
        return ob_unit(o)
    }
    if k == KN_RESIZE() && b != 0 {
        if o.v.ty.d[b] != TY_INT() { return 0 - 1 }
        let size = ob_term(f, o, b)
        ob_fact(o, f_le(o.p, zero, size))
        o.v.ln.d[r] = size
        ob_copies(f, o, r, x, zero, t_min(o.p, n, size), zero)
        let c = ob_plain(f, o, max2(o.av.d[base + 2], 0))
        if c != 0 { if ob_is_leaf_run(f, o, o.v.ty.d[x]) && o.v.ty.d[c] == e {
            let i = t_idx(o.p, 0)
            ob_fact(o, f_all(o.p, i, n, size, ob_eq(o, ob_term(f, o, ob_at(f, o, r, i)), ob_term(f, o, c))))
        } }
        ob_save(f, o, pl, r)
        return ob_unit(o)
    }
    if k == KN_REVERSE() || k == KN_ROTATE() || k == KN_SORT() || k == KN_SORT_BY() {
        if b != 0 { ob_escape(f, o, b) }
        o.v.ln.d[r] = n
        if ob_is_leaf_run(f, o, o.v.ty.d[x]) {
            if k == KN_REVERSE() {
                let i = t_idx(o.p, 0)
                let from = ob_term(f, o, ob_at(f, o, x, t_sub(o.p, t_sub(o.p, n, one), i)))
                ob_fact(o, f_all(o.p, i, zero, n, ob_eq(o, ob_term(f, o, ob_at(f, o, r, i)), from)))
            }
            if k == KN_SORT() && ob_shape(f, o, e) == SH_INT() { ob_fact(o, ob_ordered(f, o, r)) }
        }
        ob_save(f, o, pl, r)
        return ob_unit(o)
    }
    return 0 - 1
}

// The elements of r from `from` to `to` are those of x at a distance of `move`
fn ob_copies(mut f: Front, mut o: Ob, r: int, x: int, from: int, to: int, move: int) {
    if !ob_is_leaf_run(f, o, o.v.ty.d[r]) || !ob_is_leaf_run(f, o, o.v.ty.d[x]) { return }
    let i = t_idx(o.p, 0)
    let a = ob_term(f, o, ob_at(f, o, r, i))
    let b = ob_term(f, o, ob_at(f, o, x, t_add(o.p, i, move)))
    ob_fact(o, f_all(o.p, i, from, to, ob_eq(o, a, b)))
}
