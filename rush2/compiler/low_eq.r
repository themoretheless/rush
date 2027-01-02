// == of all types, and copies. Numbers and texts at once, the parts of structures one after the other, everything longer in a routine of
// its type: eq$(a, b) with two addresses, copy$ (low_mem.r). Order, hash and text of a value are written in the library (`cmp`, `hash`, `show`).

// Functions of the library that the lowering calls: module mem
fn LF_SAME() -> int { return 0 }        // same(p, q, n) -> bool
fn LF_ORDER() -> int { return 1 }       // order(p, q, n) -> int
fn LF_GROW() -> int { return 2 }        // grow<T>(home, p, used, cap, more) -> (Ptr<T>, int)

fn LF_TELL() -> int { return 3 }        // eprint
fn LF_TRAPPED() -> int { return 4 }     // Error.trapped(record of a failure)
fn LF_SIDES() -> int { return 5 }       // assert_sides(text, how a is written, a, how b is written, b)
fn lib_fn(mut f: Front, mut g: Low, i: int) -> int {
    if g.s.lib.n == 0 {
        for k in irange(0, 6) { ints_push(g.s.lib, 0) }
        let trapped = name_of_str(f.nm, "trapped")
        let tell = name_of_str(f.nm, "eprint")
        let sides = name_of_str(f.nm, "assert_sides")
        let same = name_of_str(f.nm, "same")
        let order = name_of_str(f.nm, "order")
        let more = name_of_str(f.nm, "grow")
        for d in irange(1, f.de.kind.n) {
            let name = f.de.name.d[d]
            let j = if name == same { LF_SAME() } else if name == order { LF_ORDER() } else if name == more { LF_GROW() } else { 0 - 1 }
            if name == tell { if f.de.kind.d[d] == D_FN() && f.de.own.d[d] == 0 && pkg_of(f, d) == 1 { g.s.lib.d[LF_TELL()] = d } }
            if name == sides { if f.de.kind.d[d] == D_FN() && f.de.own.d[d] == 0 && pkg_of(f, d) == 1 { g.s.lib.d[LF_SIDES()] = d } }
            if name == trapped { if f.de.kind.d[d] == D_FN() && f.de.own.d[d] != 0 && pkg_of(f, d) == 1 { g.s.lib.d[LF_TRAPPED()] = d } }
            if j >= 0 { if f.de.kind.d[d] == D_FN() && f.de.own.d[d] == 0 && pkg_of(f, d) == 1 && in_mem(f, d) { g.s.lib.d[j] = d } }
        }
    }
    if g.s.lib.d[i] == 0 { ice(f, g, "a function of the library that the compiler needs is missing", 0) }
    return g.s.lib.d[i]
}
fn in_mem(mut f: Front, d: int) -> bool {
    let nm = f.src.names.d[file_of(f, f.ast.at.d[f.de.node.d[d]])]
    let to = f.nm.start.d[nm] + f.nm.size.d[nm]
    if f.nm.size.d[nm] < 9 { return false }
    // .../mem.rush
    return f.nm.text.d[to - 9] == 47 && f.nm.text.d[to - 8] == 109 && f.nm.text.d[to - 7] == 101 && f.nm.text.d[to - 6] == 109
}
// Calls it with addresses and numbers
fn lib_call3(mut f: Front, mut g: Low, i: int, x: int, y: int, z: int) -> int {
    let d = lib_fn(f, g, i)
    if g.dead == 1 || d == 0 { return 0 - 1 }
    let c = cl_open(f, g, d, 0, g.m.pos)
    cl_val(f, g, c, 0, val1(g, x), 0, g.m.pos)
    cl_val(f, g, c, 1, val1(g, y), 0, g.m.pos)
    cl_val(f, g, c, 2, val1(g, z), 0, g.m.pos)
    return part(g, cl_go(f, g, c, 0 - 1), 0)
}


// The function `name` of a trait of the language for the types xt: a declaration, or IMPL_*, -100 = none
fn trait_member(mut f: Front, mut g: Low, item: int, name: str, xt: int) -> int {
    let td = lang_of(f, item)
    if td == 0 { return 0 - 100 }
    let d = member_find(f, td, name_of_str(f.nm, name))
    if d == 0 { return 0 - 100 }
    return fn_real(f, g, d, xt)
}

fn is_text_ty(f: Front, ty: int) -> bool { return ty == TY_STR() || of_lang(f, ty, LANG_STRING()) }
fn is_run_ty(f: Front, ty: int) -> bool {
    let k = f.ty.kind.d[ty]
    return k == K_RUN() || k == K_MRUN() || k == K_ARR() || of_lang(f, ty, LANG_LIST())
}

// Does a comparison of the bytes tell whether two values are equal? Not with floats, gaps, addresses, or an own ==
fn bytes_equal(mut f: Front, mut g: Low, ty: int) -> bool {
    if ty <= TY_U64() && ty >= TY_BOOL() { return true }
    let k = f.ty.kind.d[ty]
    if k == K_ARR() { return bytes_equal(f, g, ty_head(f.ty, f.ty.a.d[ty])) }
    if k != K_TUPLE() && k != K_NOM() { return false }
    let r = row(f, g, ty)
    if g.l.r.kind.d[r] != LK_STRUCT() || mem_bits(f, g, ty) != 0 { return false }
    if k == K_NOM() { if eq_own(f, g, ty) != 0 { return false } }
    mut sum = 0
    for i in irange(0, g.l.r.nf.d[r]) {
        let fld = g.l.r.fs.d[r] + i
        let t = g.l.f.ty.d[fld]
        if g.l.f.box.d[fld] != 0 || !bytes_equal(f, g, t) { return false }
        sum += row_of_size(f, g, t)
    }
    return sum == g.l.r.size.d[r]
}

// The function `eq` that somebody wrote for type ty, 0 = compared part by part. Its types are in g.s.real
fn eq_own(mut f: Front, mut g: Low, ty: int) -> int {
    let d = trait_member(f, g, LANG_EQ(), "eq", tl_one(f.ty, ty))
    if d <= 0 { return 0 }
    return if f.de.kind.d[f.de.own.d[d]] == D_TRAIT() { 0 } else { d }
}
// Has ty, or something inside of it, an == of its own?
fn eq_inside(mut f: Front, mut g: Low, t0: int, depth: int) -> bool {
    let ty = ty_head(f.ty, t0)
    if ty <= TY_LAST_FIXED() || depth > 200 { return false }
    upto(g.s.me.seen, ty + 1)
    if g.s.me.seen.d[ty] == g.s.me.stamp { return false }
    g.s.me.seen.d[ty] = g.s.me.stamp
    let k = f.ty.kind.d[ty]
    if k == K_NOM() { if eq_own(f, g, ty) != 0 { return true } }
    if is_run_ty(f, ty) { return eq_inside(f, g, run_elem(f, ty), depth + 1) }
    if k != K_TUPLE() && k != K_NOM() { return false }
    let w = g.s.me.w.n
    push_inner(f, g.s.me.w, ty)
    let to = g.s.me.w.n
    mut found = false
    for i in irange(w, to) { if !found { found = eq_inside(f, g, g.s.me.w.d[i], depth + 1) } }
    g.s.me.w.n = w
    return found
}

// ---- equal --------------------------------------------------------------------------------------------------------------------
// Are values a and b of type ty equal? A truth value
fn val_equal(mut f: Front, mut g: Low, a: int, b: int, ty: int, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if ty == TY_UNIT() || ty == TY_NEVER() { return truth(g, true) }
    if ty <= TY_F64() { return ar_cmp(g, OP_EQ(), ty, part(g, a, 0), part(g, b, 0)) }
    if is_text_ty(f, ty) { return bytes_same(f, g, a, b, 1, n) }
    let k = f.ty.kind.d[ty]
    if k == K_PTR() { return icmp(g, C_EQ(), T_I64(), part(g, a, 0), part(g, b, 0)) }
    if is_run_ty(f, ty) && k != K_ARR() {
        let e = run_elem(f, ty)
        if bytes_equal(f, g, e) { return bytes_same(f, g, a, b, row_of_size(f, g, e), n) }
        return eq_call(f, g, a, b, ty)
    }
    if k == K_NOM() {
        let to = eq_own(f, g, ty)
        if to != 0 { g.m.pos = n ; return part(g, call_with(f, g, to, g.s.real, a, ty, b, ty), 0) }
    }
    let r = row(f, g, ty)
    let kind = g.l.r.kind.d[r]
    if g.l.r.mem.d[r] == 0 && (kind == LK_ENUM() || kind == LK_NICHE()) && lay_parts(g, r) == 1 && !holds_values(g, r) {
        return icmp(g, C_EQ(), T_I64(), part(g, a, 0), part(g, b, 0))
    }
    if kind == LK_STRUCT() && g.l.r.mem.d[r] == 0 && g.l.r.nf.d[r] <= 8 { return fields_equal(f, g, a, b, r, ty, n) }
    return eq_call(f, g, a, b, ty)
}
fn holds_values(g: Low, r: int) -> bool {
    for i in irange(0, g.l.r.nf.d[r]) { if g.l.v.nf.d[g.l.r.fs.d[r] + i] > 0 { return true } }
    return false
}

// Length and bytes of two runs or texts; size = bytes of an element
fn bytes_same(mut f: Front, mut g: Low, a: int, b: int, size: int, n: int) -> int {
    mem_use(g, a, n)
    mem_use(g, b, n)
    let x = real(g, part(g, a, 1))
    let y = real(g, part(g, b, 1))
    let p = real(g, part(g, a, 0))
    let q = real(g, part(g, b, 0))
    if g.dead == 1 { return 0 - 1 }
    // Only for texts of the program: other values may be the same in the first walk and copies in the second
    if x == y && p == q && holder(g, a) < 0 && holder(g, b) < 0 { return truth(g, true) }
    let done = join_open(g, row(f, g, TY_BOOL()))
    let look = join_open(g, 0)
    let no = join_open(g, 0)
    edge_pair(g, icmp(g, C_EQ(), T_I64(), x, y), look, no)
    join_close(g, no)
    if g.dead == 0 { edge_to(g, done, val1(g, truth(g, false))) }
    join_close(g, look)
    if g.dead == 0 {
        edge_to(g, done, val1(g, lib_call3(f, g, LF_SAME(), p, q, iop(g, O_MUL(), T_I64(), x, num(g, size)))))
    }
    return part(g, join_close(g, done), 0)
}

// Field by field; cheap ones all at once, otherwise no further than needed
fn fields_equal(mut f: Front, mut g: Low, a: int, b: int, r: int, ty: int, n: int) -> int {
    let p = place_val(g, a, r, ty)
    let q = place_val(g, b, r, ty)
    let count = g.l.r.nf.d[r]
    mut plain = true
    for i in irange(0, count) { if g.l.f.ty.d[g.l.r.fs.d[r] + i] > TY_F64() || g.l.f.box.d[g.l.r.fs.d[r] + i] != 0 { plain = false } }
    if plain {
        mut all = truth(g, true)
        for i in irange(0, count) {
            let t = g.l.f.ty.d[g.l.r.fs.d[r] + i]
            if t > TY_NEVER() { all = iop(g, O_AND(), T_I32(), all, ar_cmp(g, OP_EQ(), t, place_part(g, part_place(f, g, p, i), 0), place_part(g, part_place(f, g, q, i), 0))) }
        }
        return all
    }
    let done = join_open(g, row(f, g, TY_BOOL()))
    for i in irange(0, count) {
        if g.dead == 0 {
            let x = part_place(f, g, p, i)
            let y = part_place(f, g, q, i)
            let c = val_equal(f, g, place_get(f, g, x, n), place_get(f, g, y, n), g.s.pl.ty.d[x], n)
            if i == count - 1 { edge_to(g, done, val1(g, c)) } else {
                let next = join_open(g, 0)
                let no = join_open(g, 0)
                edge_pair(g, c, next, no)
                join_close(g, no)
                if g.dead == 0 { edge_to(g, done, val1(g, truth(g, false))) }
                join_close(g, next)
            }
        }
    }
    return part(g, join_close(g, done), 0)
}

// ---- order -----------------------------------------------------------------------------------------------------------------------
// Below 0 when a stands in front of b, 0 when they are equal, above 0 otherwise
fn val_order(mut f: Front, mut g: Low, a: int, b: int, ty: int, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if ty == TY_UNIT() || ty == TY_NEVER() { return num(g, 0) }
    if ty <= TY_F64() { return num_order(g, ty, part(g, a, 0), part(g, b, 0)) }
    if is_text_ty(f, ty) { return text_order(f, g, a, b, n) }
    let to = trait_member(f, g, LANG_ORD(), "cmp", tl_one(f.ty, ty))
    if to <= 0 { ice(f, g, "a type without an order", n) ; return num(g, 0) }
    g.m.pos = n
    let args = g.s.real
    let rt = inst_type(f, to, args, info(f, to, I_RESULT()))
    return order_number(f, g, call_with(f, g, to, args, a, ty, b, ty), rt)
}

// By bytes, which is the order of the characters
fn text_order(mut f: Front, mut g: Low, a: int, b: int, n: int) -> int {
    mem_use(g, a, n)
    mem_use(g, b, n)
    let x = real(g, part(g, a, 1))
    let y = real(g, part(g, b, 1))
    let r = lib_call3(f, g, LF_ORDER(), part(g, a, 0), part(g, b, 0), iop(g, O_SMIN(), T_I64(), x, y))
    if g.dead == 1 { return 0 - 1 }
    return choose(g, icmp(g, C_NE(), T_I64(), r, num(g, 0)), r, num_order(g, TY_INT(), x, y))
}

// An answer of `cmp`, or of a closure of sort_by, as a number: below 0, 0, above 0
fn order_number(mut f: Front, mut g: Low, v: int, ty: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if ty == TY_BOOL() { return iun(g, O_NEG(), T_I64(), widen(g, ty, part(g, v, 0))) }
    if is_int_ty(ty) { return widen(g, ty, part(g, v, 0)) }
    return tag_part(g, place_val(g, v, row(f, g, ty), ty))
}

// ---- routines of a type ----------------------------------------------------------------------------------------------------------------
// The address of a value: its block, or a copy in the frame
fn val_address(mut f: Front, mut g: Low, v: int, ty: int) -> int {
    let r = row(f, g, ty)
    if g.l.r.mem.d[r] == 1 { return part(g, v, 0) }
    let s = slot_new(g, max2(g.l.r.size.d[r], 8), 16)
    place_put(g, place_at(g, s, 0 - 1, 0, 0, r, ty), v)
    return s
}

fn eq_call(mut f: Front, mut g: Low, a: int, b: int, ty: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    mem_use(g, a, g.m.pos)
    mem_use(g, b, g.m.pos)
    let x = real(g, val_address(f, g, a, ty))
    let y = real(g, val_address(f, g, b, ty))
    let at = ints_push(g.m.pool, x)
    ints_push(g.m.pool, y)
    let name = inst_named(f, g, 0, ty, IK_EQ())
    // A nested Eq can allocate temporary storage. Let the call graph infer
    // reads from the entire routine, just as for a direct call to Eq.eq.
    return emit(g.m, O_CALL(), T_I32(), at, 2, 0 - 1, name, 0)
}

// The heads of the routines: types of parameters and results in m.pool; the number of parameters
fn special_head(mut g: Low, kind: int, args: int) -> int {
    if kind < IK_EQ() { ints_push(g.m.pool, T_I64()) ; return 0 }
    ints_push(g.m.pool, T_I64())
    ints_push(g.m.pool, T_I64())
    if kind == IK_EQ() { ints_push(g.m.pool, T_I32()) ; return 2 }
    if kind == IK_RES() { return 2 }
    ints_push(g.m.pool, T_I64())
    if kind == IK_COPYRUN() || kind == IK_DYNCOPY() { ints_push(g.m.pool, T_I64()) }
    if kind == IK_LANES() { for i in irange(0, 2) { ints_push(g.m.pool, num_rty(args >> 1)) } ; return 4 }
    return 3
}

fn ret1(mut g: Low, x: int) {
    if g.dead == 1 { return }
    let at = ints_push(g.m.pool, real(g, x))
    emit(g.m, O_RET(), T_NONE(), at, 1, 0 - 1, 0, 0)
    g.dead = 1
}
fn ret0(mut g: Low) {
    if g.dead == 1 { return }
    emit(g.m, O_RET(), T_NONE(), g.m.pool.n, 0, 0 - 1, 0, 0)
    g.dead = 1
}

fn at_address(mut f: Front, mut g: Low, x: int, ty: int) -> int { return place_at(g, x, 0 - 1, 0, 0, row(f, g, ty), ty) }

// The body of eq$: a and b are places
fn eq_body(mut f: Front, mut g: Low, ty: int, n: int) {
    let a = at_address(f, g, fn_param(g, T_I64()), ty)
    let b = at_address(f, g, fn_param(g, T_I64()), ty)
    let r = row(f, g, ty)
    if is_run_ty(f, ty) { eq_runs(f, g, a, b, ty, n) ; return }
    if g.l.r.kind.d[r] == LK_STRUCT() { eq_fields(f, g, a, b, n) ; ret1(g, truth(g, true)) ; return }
    // Enums: first the variants, then what they hold
    let x = enum_index(f, g, a)
    eq_or_leave(g, icmp(g, C_EQ(), T_I64(), x, enum_index(f, g, b)))
    for i in irange(0, g.l.r.nf.d[r]) {
        if g.l.v.nf.d[g.l.r.fs.d[r] + i] > 0 && g.dead == 0 {
            let yes = join_open(g, 0)
            let next = join_open(g, 0)
            edge_pair(g, icmp(g, C_EQ(), T_I64(), x, num(g, i)), yes, next)
            join_close(g, yes)
            eq_fields(f, g, place_variant(g, a, i), place_variant(g, b, i), n)
            ret1(g, truth(g, true))
            join_close(g, next)
        }
    }
    ret1(g, truth(g, true))
}

// Goes on when c holds; otherwise the values differ
fn eq_or_leave(mut g: Low, c: int) {
    if g.dead == 1 { return }
    let next = join_open(g, 0)
    let out = join_open(g, 0)
    edge_pair(g, c, next, out)
    join_close(g, out)
    ret1(g, truth(g, false))
    join_close(g, next)
}
fn eq_fields(mut f: Front, mut g: Low, a: int, b: int, n: int) {
    for i in irange(0, g.l.r.nf.d[g.s.pl.row.d[a]]) { if g.dead == 0 { eq_places(f, g, part_place(f, g, a, i), part_place(f, g, b, i), n) } }
}
fn eq_places(mut f: Front, mut g: Low, x: int, y: int, n: int) { eq_or_leave(g, val_equal(f, g, place_read(g, x), place_read(g, y), g.s.pl.ty.d[x], n)) }

fn eq_runs(mut f: Front, mut g: Low, a: int, b: int, ty: int, n: int) {
    let u = run_seen(f, g, a)
    let v = run_seen(f, g, b)
    let e = run_elem(f, ty)
    let x = real(g, part(g, u, 1))
    eq_or_leave(g, icmp(g, C_EQ(), T_I64(), x, part(g, v, 1)))
    let c = count_open(g, num(g, 0), x, g.w.n)
    let i = count_at(g, c)
    eq_places(f, g, run_place(f, g, u, e, i), run_place(f, g, v, e, i), n)
    count_close(g, c)
    ret1(g, truth(g, true))
}

// ---- copies ------------------------------------------------------------------------------------------------------------------------------
// copy$: (to, from, region); copy_run$: (from, n, region) -> address
fn copy_body(mut f: Front, mut g: Low, kind: int, key: int, n: int) {
    let ty = key >> 1
    let how = if (key & 1) == 1 { MH_DEEP() } else { MH_COPY() }
    let p1 = fn_param(g, T_I64())
    let p2 = fn_param(g, T_I64())
    let reg = fn_param(g, T_I64())
    if kind == IK_COPY() {
        copy_place(f, g, at_address(f, g, p1, ty), at_address(f, g, p2, ty), ty, how, reg, n)
        ret0(g)
        return
    }
    let size = row_of_size(f, g, ty)
    // Nothing to copy keeps its address: that of no memory at all could be 0, which means None in a List<T>?
    let none = join_open(g, 0)
    let some = join_open(g, 0)
    edge_pair(g, icmp(g, C_EQ(), T_I64(), p2, num(g, 0)), none, some)
    join_close(g, none)
    ret1(g, p1)
    join_close(g, some)
    let to = mem_array(f, g, reg, p2, size)
    let c = count_open(g, num(g, 0), p2, g.w.n)
    let i = count_at(g, c)
    let r = row(f, g, ty)
    copy_place(f, g, place_elem(g, to, i, r, ty, 0), place_elem(g, p1, i, r, ty, 0), ty, how, reg, n)
    count_close(g, c)
    ret1(g, to)
}

// What stands at q goes to p, with memory of its own
fn copy_place(mut f: Front, mut g: Low, p: int, q: int, ty: int, how: int, reg: int, n: int) {
    let r = g.s.pl.row.d[q]
    let kind = g.l.r.kind.d[r]
    let own = copy_impl(f, g, ty)
    if own != 0 {
        // A container of the library: its own `copy`, with memory from the region that is wanted here
        g.m.pos = n
        g.s.me.over = reg
        place_put(g, p, call_with(f, g, own, g.s.real, place_now(g, q), ty, 0, 0))
        g.s.me.over = 0 - 1
        return
    }
    if (mem_bits(f, g, ty) & (if how == MH_COPY() { MV_OWN() } else { MV_OWN() + MV_SEE() })) == 0 {
        if g.l.r.mem.d[r] == 1 { bytes_copy(g, place_addr(g, p), place_addr(g, q), g.l.r.size.d[r]) } else { place_put(g, p, place_now(g, q)) }
        return
    }
    if f.ty.kind.d[ty] == K_ARR() {
        let e = run_elem(f, ty)
        let er = row(f, g, e)
        let c = count_open(g, num(g, 0), num(g, f.ty.a.d[ty_head(f.ty, f.ty.b.d[ty])]), g.w.n)
        let i = count_at(g, c)
        copy_place(f, g, place_elem(g, place_addr(g, p), i, er, e, 0), place_elem(g, place_addr(g, q), i, er, e, 0), e, how, reg, n)
        count_close(g, c)
        return
    }
    if kind == LK_STRUCT() && !is_text_ty(f, ty) && !is_run_ty(f, ty) { copy_parts(f, g, p, q, how, reg, n) ; return }
    if kind == LK_ENUM() || kind == LK_NICHE() || kind == LK_SHARED() || kind == LK_MENUM() {
        // Everything as it is, then the variants that hold something. What lies in an enum whose variants share their parts has no address of its own
        if g.s.pl.m.d[p] >= 0 || g.s.pl.m.d[q] >= 0 { place_put(g, p, place_now(g, q)) } else { bytes_copy(g, place_addr(g, p), place_addr(g, q), g.l.r.size.d[r]) }
        let done = join_open(g, 0)
        for i in irange(0, g.l.r.nf.d[r]) {
            if variant_owns(f, g, r, i, how) && g.dead == 0 {
                let yes = join_open(g, 0)
                let next = join_open(g, 0)
                edge_pair(g, is_variant(g, q, i), yes, next)
                join_close(g, yes)
                copy_parts(f, g, place_variant(g, p, i), place_variant(g, q, i), how, reg, n)
                edge_to(g, done, no_val())
                join_close(g, next)
            }
        }
        edge_to(g, done, no_val())
        join_close(g, done)
        return
    }
    place_put(g, p, copy_value(f, g, place_now(g, q), ty, how, reg, n))
}
fn place_now(mut g: Low, q: int) -> int {
    let v = place_read(g, q)
    for i in irange(0, lay_parts(g, g.s.pl.row.d[q])) { part_set(g, v, i, real(g, part(g, v, i))) }
    return v
}
fn variant_owns(mut f: Front, mut g: Low, r: int, i: int, how: int) -> bool {
    let vr = g.l.r.fs.d[r] + i
    for k in irange(0, g.l.v.nf.d[vr]) {
        let fld = g.l.v.fs.d[vr] + k
        if g.l.f.box.d[fld] != 0 || (mem_bits(f, g, g.l.f.ty.d[fld]) & (if how == MH_COPY() { MV_OWN() } else { MV_OWN() + MV_SEE() })) != 0 { return true }
    }
    return false
}

fn copy_parts(mut f: Front, mut g: Low, p: int, q: int, how: int, reg: int, n: int) {
    let r = g.s.pl.row.d[q]
    for i in irange(0, g.l.r.nf.d[r]) {
        let fld = g.l.r.fs.d[r] + i
        let t = g.l.f.ty.d[fld]
        if g.l.f.box.d[fld] != 0 && g.dead == 0 {
            // A block behind an address: a new one
            let from = part_place(f, g, q, i)
            let to = copy_box(f, g, t, how, reg, place_addr(g, from))
            // In an enum whose variants share their parts the field stands where its part does
            if g.s.pl.m.d[p] >= 0 { place_store(g, p, g.l.f.part.d[fld], to) } else {
                put_store(g, g.s.pl.a.d[p], g.s.pl.b.d[p], g.s.pl.c.d[p] + g.l.f.off.d[fld], M_I64(), to)
            }
        } else if g.dead == 0 { copy_place(f, g, part_place(f, g, p, i), part_place(f, g, q, i), t, how, reg, n) }
    }
}
