// Expressions and statements. `ex` gives the value of an expression after its conversions, `go` sends it to a destination (low_dest.r),
// `pl` gives the place it names.

// An undefined value of a type: where control does not come
fn none_of(mut f: Front, mut g: Low, ty: int) -> int {
    let n = lay_parts(g, row(f, g, ty))
    if n == 0 { return no_val() }
    return val_new(g, n)
}

// Expressions with several ways to their end hand the destination down
fn has_ways(f: Front, n: int, k: int) -> bool {
    if k == N_BIN() { return f.ast.a.d[n] == OP_ELSE() }
    return k == N_CALL() || k == N_BLOCK() || k == N_IF() || k == N_MATCH() || k == N_TRY() || k == N_CONST_IF() || k == N_LOOP() || k == N_REGION() ||
           k == N_SCOPE() || k == N_ATTEMPT()
}

fn ex(mut f: Front, mut g: Low, n: int) -> int {
    if g.dead == 1 { return none_of(f, g, ty_after(f, g, n)) }
    let k = f.ast.k.d[n]
    if (f.ast.cv.d[n] & 255) == CV_PLACES() { return ex_places(f, g, n) }
    if g.s.kept.n > 0 {
        let kept = kept_value(g, n)
        if kept != 0 { return kept }
    }
    if k == N_CALL() {
        mut r = go_call(f, g, n, 0 - 1)
        if g.dead == 1 { return none_of(f, g, ty_after(f, g, n)) }
        // The place that a function gives, read at once
        if gives_place(f, n) { r = place_get(f, g, place_given(f, g, r, ty_of(f, g, n)), n) }
        if g.s.ext.sizes.n > 0 { dim_binding(f, g, f.ast.ty.d[n], r, ty_made(f, g, n), n) }
        return conv_all(f, g, n, r)
    }
    if has_ways(f, n, k) {
        let d = dest_join(f, g, ty_after(f, g, n), n)
        go(f, g, n, d)
        return dest_close(g, d)
    }
    if (f.ast.cv.d[n] & 255) == CV_GROW() && (k == N_ARRAY() || k == N_REPEAT() || k == N_FSTR()) {
        // The literal is a list or a String at once; what stands behind that step (an option around it) follows
        let to = conv_type(f, g, n, 0, ty_made(f, g, n))
        let grown = if k == N_ARRAY() { list_literal(f, g, n, to) } else if k == N_REPEAT() { list_repeat(f, g, n, to) } else { place_read(g, ftext_string(f, g, n)) }
        return if g.dead == 1 { none_of(f, g, ty_after(f, g, n)) } else { conv_rest(f, g, n, 1, grown, to) }
    }
    let v = ex_raw(f, g, n, k)
    if g.dead == 1 { return none_of(f, g, ty_after(f, g, n)) }
    return conv_all(f, g, n, v)
}

// Values that were computed before their turn: what an index does stands in front of what the value of an assignment does
fn kept_value(g: Low, n: int) -> int {
    mut i = 0
    while i < g.s.kept.n {
        if g.s.kept.d[i] == n && g.s.kept.d[i + 1] == g.s.act { return g.s.kept.d[i + 2] }
        i += 3
    }
    return 0
}

// The value before the conversions
fn ex_raw(mut f: Front, mut g: Low, n: int, k: int) -> int {
    if k == N_NAME() {
        let rf = f.ast.rf.d[n]
        if rk(rf) == RK_LOCAL() {
            let p = var_place(f, g, rnum(rf), n)
            // A second name where a type parameter stands for `mut T`: the address, not what stands there
            if ty_kind(f, ty_of(f, g, n)) == K_MUT() && ty_kind(f, g.s.pl.ty.d[p]) != K_MUT() { return place_lend(g, p) }
            return place_get(f, g, p, n)
        }
        // In the invariant of a structure
        if rk(rf) == RK_FIELD() { return place_get(f, g, part_place(f, g, g.s.ext.say.self, rnum(rf)), n) }
        return ex_path(f, g, n)
    }
    if k == N_INT() { return ex_int(f, g, n) }
    if k == N_BIN() { return ex_bin(f, g, n) }
    if k == N_FIELD() || k == N_TUPAT() {
        if rk(f.ast.rf.d[n]) == RK_BUILTIN() { return ex_meta(f, g, n) }
        if rk(f.ast.rf.d[n]) != RK_FIELD() { return ex_path(f, g, n) }
        return place_get(f, g, pl_named(f, g, n, k), n)
    }
    if k == N_INDEX() { return ex_index(f, g, n) }
    if k == N_UN() { return ex_un(f, g, n) }
    if k == N_STR() || k == N_BYTES() { return ex_text(f, g, n) }
    if k == N_FLOAT() { return ex_float(f, g, n) }
    if k == N_BOOL() { return val1(g, truth(g, f.ast.a.d[n] != 0)) }
    if k == N_CHAR() { return val1(g, kst(g, num_rty(ty_of(f, g, n)), f.ast.a.d[n])) }
    if k == N_NONE() { return variant_value(f, g, ty_of(f, g, n), OPT_NONE(), variant_of(f, g, ty_of(f, g, n), OPT_NONE(), no_val(), 0, n)) }
    if k == N_UNIT() { return no_val() }
    if k == N_CHAIN() { return ex_chain(f, g, n) }
    if k == N_IS() { return ex_is(f, g, n) }
    if k == N_TUPLE() { return ex_tuple(f, g, n) }
    if k == N_ARRAY() { return ex_array(f, g, n) }
    if k == N_REPEAT() { return ex_repeat(f, g, n) }
    if k == N_CLOSURE() { return val1(g, closure_thing(f, g, n)) }
    if k == N_FSTR() { return ex_ftext(f, g, n) }
    if k == N_RANGE() { return ex_range(f, g, n) }
    if k == N_MUT() { return ex_mut(f, g, n) }
    if k == N_INST() { return ex_path(f, g, n) }
    return ex_rest(f, g, n, k)
}

fn ex_rest(mut f: Front, mut g: Low, n: int, k: int) -> int {
    if k >= N_LET() && k <= N_TLET() { st(f, g, n) ; return no_val() }
    if k == N_OLD() { return ex_old(f, g, n) }
    if k == N_QUANT() { return ex_truth(f, g, n) }
    if k == N_SPAWN() { return ex_spawn(f, g, n) }
    if k == N_MAP() { return ex_map(f, g, n) }
    if k == N_REDUCE() { return ex_reduce(f, g, n) }
    if k == N_LETCOND() { return ex_truth(f, g, n) }
    if k == N_HOLE() {
        trap(g, site_at(f, g, K_OTHER(), n))
        return no_val()
    }
    ice(f, g, "an expression that nobody can lower", n)
    g.dead = 1
    return no_val()
}

// How many elements [x; count] has. When the checker knows it, it has computed it with the types; the parts of the expression have none
fn repeat_count(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    if f.ty.kind.d[ty] == K_ARR() { return num(g, f.ty.a.d[ty_head(f.ty, f.ty.b.d[ty])]) }
    return part(g, ex(f, g, f.ast.b.d[n]), 0)
}

// ---- constants -----------------------------------------------------------------------------------------------------------
fn ex_int(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    let x = f.ast.a.d[n]
    if is_float_ty(ty) { return val1(g, fconst(g, ty, x, f.ast.b.d[n] != 0)) }
    if !is_int_ty(ty) && ty != TY_CHAR() && ty != TY_BOOL() { ice(f, g, "a number of a type that is none", n) ; return val1(g, num(g, 0)) }
    if is_int_ty(ty) && number_bits(ty) < 64 {
        // Generic code put the number where a small type came: the check could not know it. 128 may stand behind a minus
        let most = if is_signed_ty(ty) { 1 << (number_bits(ty) - 1) } else { (1 << number_bits(ty)) - 1 }
        if f.ast.b.d[n] != 0 || x > most || x < 0 {
            let e = low_err(f, g, 345, n)
            say(f, "this number does not fit into `")
            say_ty(f, ty)
            say(f, "`, the type that it has here")
            why(f, e, f.ast.at.d[n])
            say(f, "test the type first, or convert the number where the type is known")
            g.dead = 1
            return none_of(f, g, ty)
        }
    }
    return val1(g, kst(g, num_rty(ty), x))
}

fn ex_float(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    if num_rty(ty) == T_F64() { return val1(g, kst(g, T_F64(), f.ast.a.d[n])) }
    return val1(g, half_round(g, ty, kst(g, T_F32(), f.ast.b.d[n])))
}

// Text in the data of the program, one copy for equal texts
fn ex_text(mut f: Front, mut g: Low, n: int) -> int { return text_const(g, f.src.lits, f.ast.a.d[n], f.ast.b.d[n]) }

fn text_const(mut g: Low, b: Bytes, at: int, n: int) -> int {
    let v = val2(g, num(g, 16), num(g, n))
    if n > 0 {
        let name = name_of(g.m.names, b.d, at, n)
        mut d = imap_get(g.s.texts, name + 1)
        if d == 0 {
            d = data_name(g, "text$")
            imap_put(g.s.texts, name + 1, d)
            let start = g.m.bytes.n
            put_slice(g.m.bytes, b.d, at, n)
            dat_add(g.m, d, 1, start, n, 0)
            imap_put(g.s.texts, (1 << 40) + d, name + 1)
        }
        g.vp.d[v] = addr_of(g, d)
    }
    hold_set(g, v, 0 - 1, 0, WAY_RO())
    return v
}

// The text v when it is known: a name of g.m, -1 = made while the program runs
fn text_known(mut g: Low, v: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let n = real(g, part(g, v, 1))
    if !is_kst(g, n) { return 0 - 1 }
    if cval(g, n) == 0 { return name_of_str(g.m.names, "") }
    let p = real(g, part(g, v, 0))
    if g.m.ins.op[p] != O_ADDR() { return 0 - 1 }
    let t = imap_get(g.s.texts, (1 << 40) + g.m.ins.x[p]) - 1
    if t >= 0 { if g.m.names.size.d[t] != cval(g, n) { return 0 - 1 } }
    return t
}

// A new name for data of the program
fn data_name(mut g: Low, s: str) -> int {
    g.s.ndata += 1
    mut b = bytes_new(24)
    put_str(b, s)
    put_int(b, g.s.ndata)
    return name_of(g.m.names, b.d, 0, b.n)
}

// ---- names -----------------------------------------------------------------------------------------------------------------
fn var_place(mut f: Front, mut g: Low, v: int, n: int) -> int {
    let r = var_row(f, g, v)
    if g.s.vr.pl.d[r] < 0 {
        ice(f, g, "a variable is used before its declaration", n)
        g.s.vr.pl.d[r] = place_val(g, none_of(f, g, cty(f, g, f.lo.ty.d[v])), row(f, g, cty(f, g, f.lo.ty.d[v])), cty(f, g, f.lo.ty.d[v]))
    }
    return g.s.vr.pl.d[r]
}

// Reading a place is an event when it lies in memory. What stands in a constant is known
fn place_get(mut f: Front, mut g: Low, p: int, n: int) -> int {
    if g.s.pl.k.d[p] == PW_COL() { mem_use_place(g, p, n) }
    if g.s.pl.k.d[p] == PW_MEM() {
        if !place_mem(g, p) {
            let known = kv_seen(f, g, p)
            if known != 0 { return known }
            mem_use_place(g, p, n)
        }
    }
    return place_read(g, p)
}

// A name or path that stands for a declaration, a variant or a number of a type
fn ex_path(mut f: Front, mut g: Low, n: int) -> int {
    let rf = f.ast.rf.d[n]
    let ty = ty_of(f, g, n)
    let r = rk(rf)
    if r == RK_VARIANT() {
        if ty_kind(f, ty) == K_FN() { return val1(g, thing_new(g, CT_VARIANT(), ty_head(f.ty, f.ty.b.d[ty]), rnum(rf), 0)) }
        return variant_value(f, g, ty, rnum(rf), variant_of(f, g, ty, rnum(rf), no_val(), 0, n))
    }
    if r == RK_DECL() || r == RK_METHOD() {
        let d = rnum(rf)
        let k = f.de.kind.d[d]
        if k == D_CONST() {
            // The constant of a trait is that of the type
            let to = fn_real(f, g, d, ctl(f, g, f.ast.xt.d[n]))
            if to < 0 { ice(f, g, "a constant without a value", n) ; return none_of(f, g, ty) }
            return const_value(f, g, to, g.s.real, ty, n)
        }
        if k == D_STATIC() { return place_get(f, g, static_place(f, g, d, n), n) }
        return val1(g, thing_new(g, CT_FN(), d, ctl(f, g, f.ast.xt.d[n]), 0))
    }
    if r == RK_TYPE() && rnum(rf) != 0 {
        let t = cty(f, g, rnum(rf))
        // -1: known only when the program runs, then it stands in the shape of an argument
        if f.ty.kind.d[t] == K_NUM() && f.ty.a.d[t] < 0 { return val1(g, dim_of_arg(f, g, rnum(rf), n)) }
        return val1(g, num(g, f.ty.a.d[t]))
    }
    if r == RK_NEW() || r == RK_TYPE() && ty_kind(f, ty) == K_FN() { return val1(g, thing_new(g, CT_VARIANT(), ty_head(f.ty, f.ty.b.d[ty]), 0 - 1, 0)) }
    ice(f, g, "a name without a meaning", n)
    return none_of(f, g, ty)
}

// ---- places ------------------------------------------------------------------------------------------------------------------
// The place an expression names; a value that has none gets one that nobody can change
fn pl(mut f: Front, mut g: Low, n: int) -> int {
    if f.ast.cv.d[n] == 0 && g.dead == 0 {
        let p = pl_named(f, g, n, f.ast.k.d[n])
        if p >= 0 { return p }
    }
    let ty = ty_after(f, g, n)
    let v = ex(f, g, n)
    return pl_through(f, g, place_val(g, v, row(f, g, ty), ty))
}

// The place that n names before its conversions, -1 = none
fn pl_named(mut f: Front, mut g: Low, n: int, k: int) -> int {
    let rf = f.ast.rf.d[n]
    if k == N_NAME() {
        if rk(rf) == RK_LOCAL() { return var_place(f, g, rnum(rf), n) }
        if rk(rf) == RK_FIELD() { return part_place(f, g, g.s.ext.say.self, rnum(rf)) }
        if rk(rf) == RK_DECL() { if f.de.kind.d[rnum(rf)] == D_STATIC() { return static_place(f, g, rnum(rf), n) } }
        return 0 - 1
    }
    if (k == N_FIELD() || k == N_TUPAT()) && rk(rf) == RK_FIELD() {
        let of = pl_through(f, g, pl(f, g, f.ast.a.d[n]))
        return pl_field(f, g, n, of)
    }
    if k == N_FIELD() && rk(rf) == RK_DECL() { if f.de.kind.d[rnum(rf)] == D_STATIC() { return static_place(f, g, rnum(rf), n) } }
    if k == N_INDEX() {
        if rk(rf) == RK_METHOD() { return index_place(f, g, n) }
        if is_piece(f, g, n) { let pty = ty_of(f, g, n) ; return place_val(g, tensor_piece(f, g, n, true), row(f, g, pty), pty) }
        // A lane is no place
        if is_lanes(f, ty_after(f, g, f.ast.a.d[n])) { return 0 - 1 }
        if !index_part(f, n) { return pl_element(f, g, n) }
    }
    if k == N_CALL() {
        if rk(rf) == RK_BUILTIN() { if rnum(rf) == MQ_GET() || rnum(rf) == MQ_AT() { return meta_place(f, g, n) } }
        if gives_place(f, n) { return place_given(f, g, go_call(f, g, n, 0 - 1), ty_of(f, g, n)) }
    }
    if k == N_MUT() { return pl(f, g, f.ast.a.d[n]) }
    return 0 - 1
}

fn pl_field(mut f: Front, mut g: Low, n: int, of: int) -> int {
    let field = rnum(f.ast.rf.d[n])
    seal_error(f, g, g.s.pl.ty.d[of], n)
    if of_lang(f, g.s.pl.ty.d[of], LANG_SOA()) { if is_column(f, n) { return col_place(f, g, of, field, n) } }
    return part_place(f, g, of, field)
}

// The place that a function gave as its result: an address, or a place of this function (see ex_mut)
fn place_given(mut f: Front, mut g: Low, v: int, ty: int) -> int { return pl_through(f, g, place_val(g, v, row(f, g, ty), ty)) }

// A value of type mut T is the address of a place
fn pl_through(mut f: Front, mut g: Low, p: int) -> int {
    let ty = g.s.pl.ty.d[p]
    if f.ty.kind.d[ty] != K_MUT() { return p }
    let to = ty_head(f.ty, f.ty.a.d[ty])
    let x = place_part(g, p, 0)
    if is_thing(x) { if g.th.k.d[thing_row(x)] == CT_PLACE() { return g.th.a.d[thing_row(x)] } }
    let q = place_at(g, x, 0 - 1, 0, way_flags(g.s.pl.way.d[p]), row(f, g, to), to)
    mut from = g.s.pl.who.d[p] + (g.s.pl.path.d[p] << 32)
    if g.s.pl.who.d[p] >= 0 { from = lent_find(g, g.s.pl.who.d[p], g.s.pl.path.d[p]) }
    place_hold(g, q, if g.s.pl.who.d[p] < 0 { 0 - 1 } else { from & 4294967295 }, from >> 32, g.s.pl.way.d[p])
    return q
}

// ---- elements -------------------------------------------------------------------------------------------------------------------
fn run_elem(f: Front, ty: int) -> int {
    let k = f.ty.kind.d[ty]
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() { return ty_head(f.ty, f.ty.a.d[ty]) }
    if k == K_NOM() && f.ty.b.d[ty] != 0 { return ty_head(f.ty, tl_at(f.ty, f.ty.b.d[ty], 0)) }
    return TY_U8()
}

// What stands at q as address and number of elements
fn run_seen(mut f: Front, mut g: Low, q: int) -> int {
    let ty = g.s.pl.ty.d[q]
    let k = f.ty.kind.d[ty]
    if g.dead == 1 { return val2(g, 0 - 1, 0 - 1) }
    if k == K_ARR() {
        let r = val2(g, place_addr(g, place_open(g, q)), num(g, f.ty.a.d[ty_head(f.ty, f.ty.b.d[ty])]))
        hold_set(g, r, g.s.pl.who.d[q], g.s.pl.path.d[q], bor(g.s.pl.way.d[q], MF_LOOK()))
        return r
    }
    let v = place_read(g, q)
    if k == K_MRUN() { lent_seen(g, v) }
    if lay_parts(g, g.s.pl.row.d[q]) > 2 { return freeze(f, g, v, ty, 0) }
    return v
}

// Place number `index` of the run v with elements of type e
fn run_place(mut f: Front, mut g: Low, v: int, e: int, index: int) -> int {
    let way = hold_way(g, v)
    let who = holder(g, v)
    let look = (way & MF_LOOK()) != 0
    let er = row(f, g, e)
    let p = place_elem(g, part(g, v, 0), index, er, e, way)
    if who < 0 { place_hold(g, p, who, 0, way_keep(way)) ; return p }
    if look && (way & MF_THRU()) == 0 { place_hold(g, p, who, mt_elem(g.t, hold_path(g, v)), way - MF_LOOK()) }
    else { place_hold(g, p, who, hold_path(g, v), bor(way & 0 - 1 - MF_LOOK(), MF_THRU())) }
    return p
}

fn run_address(mut f: Front, mut g: Low, v: int, e: int, index: int) -> int {
    return iop(g, O_ADD(), T_I64(), part(g, v, 0), iop(g, O_MUL(), T_I64(), index, num(g, row_of_size(f, g, e))))
}

fn index_part(f: Front, n: int) -> bool {
    let list = f.ast.b.d[n]
    if list_len(f.ast, list) != 1 { return false }
    let x = list_at(f.ast, list, 0)
    if f.ast.k.d[x] == N_RANGE() { return true }
    return f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[x])] == K_NOM()
}

// An index or a bound as a whole number; ^i counts from the end
fn ex_bound(mut f: Front, mut g: Low, x: int, len: int) -> int { return bound_at(f, g, x, bound_number(f, g, x), len) }
// The number that is written there. The length counts for ^i only after everything between the brackets was computed
fn bound_number(mut f: Front, mut g: Low, x: int) -> int {
    let e = if f.ast.k.d[x] == N_FROMEND() { f.ast.a.d[x] } else { x }
    return widen(g, ty_after(f, g, e), part(g, ex(f, g, e), 0))
}
fn bound_at(f: Front, mut g: Low, x: int, i: int, len: int) -> int { return if f.ast.k.d[x] == N_FROMEND() { iop(g, O_SUB(), T_I64(), len, i) } else { i } }

// The element of a run, list or array; the index is checked
// Place q of expression n after something else was computed that may have changed it. A list that is wanted as a run is a value of its own (address and
// length), so it is looked up once more; an expression that does something is computed once only
fn place_again(mut f: Front, mut g: Low, n: int, q: int) -> int {
    if g.s.pl.k.d[q] != PW_VAL() || changes_runs(g, n) || has_call(g, n) || g.dead == 1 { return q }
    return pl_through(f, g, pl(f, g, n))
}
fn pl_element(mut f: Front, mut g: Low, n: int) -> int {
    let o = f.ast.a.d[n]
    if is_tensor(f, ty_under(f, g, o)) { return pl_tensor(f, g, n) }
    return pl_element_in(f, g, n, pl_through(f, g, pl(f, g, o)))
}

fn pl_element_in(mut f: Front, mut g: Low, n: int, container: int) -> int {
    let o = f.ast.a.d[n]
    mut q = container
    let x = list_at(f.ast, f.ast.b.d[n], 0)
    let ety = run_elem(f, g.s.pl.ty.d[q])
    mut v = run_seen(f, g, q)
    if changes_runs(g, x) && g.dead == 0 {
        // The index is computed before anybody looks at the list
        let k = bound_number(f, g, x)
        q = place_again(f, g, o, q)
        v = run_seen(f, g, q)
        let i = bound_at(f, g, x, k, part(g, v, 1))
        index_check(f, g, n, i, part(g, v, 1))
        return run_place(f, g, v, ety, i)
    }
    let j = ex_bound(f, g, x, part(g, v, 1))
    index_check(f, g, n, j, part(g, v, 1))
    return run_place(f, g, v, ety, j)
}

fn index_check(mut f: Front, mut g: Low, n: int, i: int, len: int) {
    if g.dead == 1 { return }
    let x = real(g, i)
    let m = real(g, len)
    if is_kst(g, x) && is_kst(g, m) { if ult(cval(g, x), cval(g, m)) { return } }
    if !chk_wanted(f, g, n, K_INDEX()) { return }
    emit(g.m, O_CHKIDX(), T_NONE(), x, m, 0 - 1, site_at(f, g, K_INDEX(), n), 0)
}

fn ex_index(mut f: Front, mut g: Low, n: int) -> int {
    let rf = f.ast.rf.d[n]
    if rk(rf) == RK_METHOD() && is_tensor(f, ty_under(f, g, f.ast.a.d[n])) { return ex_packed(f, g, n) }
    if rk(rf) == RK_METHOD() { return place_get(f, g, index_place(f, g, n), n) }
    if is_piece(f, g, n) { return tensor_piece(f, g, n, false) }
    let o = f.ast.a.d[n]
    if is_lanes(f, ty_after(f, g, o)) {
        let v = ex(f, g, o)
        let i = ex(f, g, list_at(f.ast, f.ast.b.d[n], 0))
        return val1(g, simd_at(f, g, n, ty_after(f, g, o), v, part(g, i, 0)))
    }
    if index_part(f, n) { return ex_part(f, g, n) }
    return place_get(f, g, pl_element(f, g, n), n)
}

// xs[a..b]
fn ex_part(mut f: Front, mut g: Low, n: int) -> int {
    let ob = f.ast.a.d[n]
    mut q = pl_through(f, g, pl(f, g, ob))
    let oty = g.s.pl.ty.d[q]
    let x = list_at(f.ast, f.ast.b.d[n], 0)
    mut v = run_seen(f, g, q)
    mut a = num(g, 0)
    mut b = 0 - 1
    if f.ast.k.d[x] == N_RANGE() {
        let from = f.ast.a.d[x]
        let to = f.ast.b.d[x]
        if from != 0 { a = bound_number(f, g, from) }
        if to != 0 { b = bound_number(f, g, to) }
        if changes_runs(g, x) { q = place_again(f, g, ob, q) ; v = run_seen(f, g, q) }
        let len = part(g, v, 1)
        if from != 0 { a = bound_at(f, g, from, a, len) }
        if to == 0 { b = len } else {
            b = bound_at(f, g, to, b, len)
            if f.ast.c.d[x] == 1 { b = iop(g, O_ADD(), T_I64(), b, num(g, 1)) }
        }
    } else {
        let r = ex(f, g, x)
        a = part(g, r, 0)
        b = part(g, r, 1)
    }
    if changes_runs(g, x) { v = run_seen(f, g, q) }
    let total = part(g, v, 1)
    let e = run_elem(f, oty)
    part_check(f, g, n, a, b, total)
    let text = ty_of(f, g, n) == TY_STR()
    if text { cut_check(f, g, n, v, a, total) ; cut_check(f, g, n, v, b, total) }
    let w = val2(g, run_address(f, g, v, e, a), iop(g, O_SUB(), T_I64(), b, a))
    hold_set(g, w, holder(g, v), hold_path(g, v), bor(hold_way(g, v), MF_PART()))
    return w
}

// a <= b <= n
fn part_check(mut f: Front, mut g: Low, n: int, a: int, b: int, len: int) {
    if g.dead == 1 || !chk_wanted(f, g, n, K_SLICE()) { return }
    let site = site_at(f, g, K_SLICE(), n)
    must(g, icmp(g, C_ULE(), T_I64(), b, len), site)
    must(g, icmp(g, C_ULE(), T_I64(), a, b), site)
}

// Position i of a text is not inside of a character
fn cut_check(mut f: Front, mut g: Low, n: int, v: int, i: int, len: int) {
    if g.dead == 1 { return }
    let x = real(g, i)
    let m = real(g, len)
    if x == m || is_kst(g, x) && cval(g, x) == 0 { return }
    let site = site_at(f, g, K_SLICE(), n)
    let done = join_open(g, 0)
    let look = join_open(g, 0)
    edge_pair(g, icmp(g, C_ULT(), T_I64(), x, m), look, done)
    join_close(g, look)
    // The bytes inside of a character are 128 to 191. Not a comparison: the message would show the byte as a bound
    let c = put_load(g, T_I64(), part(g, v, 0), x, 0, M_U8() + (hold_way(g, v) & 0))
    must(g, iun(g, O_TRUNC(), T_I32(), iop(g, O_XOR(), T_I64(), iop(g, O_AND(), T_I64(), c, num(g, 192)), num(g, 128))), site)
    edge_to(g, done, no_val())
    join_close(g, done)
}

// mut x as a value: a run whose elements may change, or the address of the place
fn ex_mut(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    let x = f.ast.a.d[n]
    let ways = f.ast.k.d[x]
    // A chain over places, in the head of a loop
    if ways == N_CALL() && ty_kind(f, ty) != K_MRUN() && !gives_place(f, x) { return ex(f, g, x) }
    if ty_kind(f, ty) == K_MRUN() {
        if ways == N_INDEX() && f.ast.rf.d[x] == 0 && index_part(f, x) { return run_excl(g, ex_part(f, g, x), n) }
        return run_excl(g, run_seen(f, g, pl_through(f, g, pl(f, g, x))), n)
    }
    return place_lend(g, pl_through(f, g, pl(f, g, x)))
}
// Place p as a value of type mut T
fn place_lend(mut g: Low, p: int) -> int {
    // A variable in registers has no address: the expansion around this knows it as a place
    if g.s.pl.k.d[p] != PW_MEM() && !place_mem(g, p) { return val1(g, thing_new(g, CT_PLACE(), p, 0, 0)) }
    let v = val1(g, place_addr(g, p))
    hold_set(g, v, g.s.pl.who.d[p], g.s.pl.path.d[p], g.s.pl.way.d[p])
    return v
}

fn CT_PLACE() -> int { return 7 }       // a = place

// The run v is changed through this value only
fn run_excl(mut g: Low, v: int, n: int) -> int {
    if holder(g, v) < 0 || g.dead == 1 { return v }
    lent_seen(g, v)
    let r = val2(g, part(g, v, 0), part(g, v, 1))
    mem_at(g)
    hold_set(g, r, share_name(g, mt_excl(g.t, holder(g, v), hold_path(g, v), n), holder(g, v)), 0, bor(way_keep(hold_way(g, v)) + (way_mt(hold_way(g, v)) & 0 - 1 - MF_PART()), MF_LOOK()))
    return r
}

// ---- operators --------------------------------------------------------------------------------------------------------------------
// Can x be computed although nobody asked for it, and is that cheaper than a jump?
fn is_cheap(f: Front, x: int, deep: int) -> bool {
    let k = f.ast.k.d[x]
    if k == N_INT() || k == N_BOOL() || k == N_CHAR() || k == N_FLOAT() { return true }
    if f.ast.cv.d[x] != 0 { if (f.ast.cv.d[x] & 255) != CV_WIDEN() || (f.ast.cv.d[x] >> 8 & 255) != 0 { return false } }
    if k == N_NAME() { return rk(f.ast.rf.d[x]) == RK_LOCAL() && ty_head(f.ty, f.ast.ty.d[x]) <= TY_F64() }
    if deep > 3 { return false }
    if k == N_FIELD() || k == N_TUPAT() {
        if rk(f.ast.rf.d[x]) != RK_FIELD() || ty_head(f.ty, f.ast.ty.d[x]) > TY_F64() { return false }
        mut o = f.ast.a.d[x]
        while f.ast.k.d[o] == N_FIELD() || f.ast.k.d[o] == N_TUPAT() { o = f.ast.a.d[o] }
        return f.ast.k.d[o] == N_NAME() && rk(f.ast.rf.d[o]) == RK_LOCAL()
    }
    if k == N_UN() { return f.ast.a.d[x] == OP_NOT() && f.ast.rf.d[x] == 0 && is_cheap(f, f.ast.b.d[x], deep + 1) }
    if k == N_BIN() {
        let op = f.ast.a.d[x]
        if op < OP_EQ() || op > OP_LOR() || f.ast.rf.d[x] != 0 { return false }
        return is_cheap(f, f.ast.b.d[x], deep + 1) && is_cheap(f, f.ast.c.d[x], deep + 1)
    }
    return false
}

fn ex_bin(mut f: Front, mut g: Low, n: int) -> int {
    let op = f.ast.a.d[n]
    let a = f.ast.b.d[n]
    let b = f.ast.c.d[n]
    if op == OP_LAND() || op == OP_LOR() {
        if !is_cheap(f, b, 0) || !is_cheap(f, a, 0) { return ex_truth(f, g, n) }
        let p = part(g, ex(f, g, a), 0)
        let q = part(g, ex(f, g, b), 0)
        return val1(g, iop(g, if op == OP_LAND() { O_AND() } else { O_OR() }, T_I32(), p, q))
    }
    if op <= OP_REM() { if tensor_op(f, g, n) { return tensor_bin(f, g, n) } }
    let ty = ty_after(f, g, a)
    if (op == OP_ADD() || op == OP_SUB()) && is_lanes(f, ty_of(f, g, n)) {
        if is_float_ty(lane_ty(f, ty_of(f, g, n))) && is_product(f, g, a) != is_product(f, g, b) { return simd_sum_of(f, g, n, op, a, b) }
    }
    else if (op == OP_ADD() || op == OP_SUB()) && is_float_ty(ty) { if by_machine(f, g, n) && is_product(f, g, a) != is_product(f, g, b) { return ex_fused(f, g, n, op, ty, a, b) } }
    let product = struct_fuses(f, g, n, op, a, b)
    if product != 0 { return ex_struct_fused(f, g, n, op, a, b, product) }
    if rk(f.ast.rf.d[n]) == RK_METHOD() { return op_call(f, g, n, a, b) }
    mut x = ex(f, g, a)
    if changes_runs(g, b) { x = mem_snap(f, g, x, ty, a) }
    let y = ex(f, g, b)
    if g.dead == 1 { return none_of(f, g, ty_of(f, g, n)) }
    if is_lanes(f, ty) || is_lanes(f, ty_after(f, g, b)) { return simd_op(f, g, n, op, x, ty, y, ty_after(f, g, b)) }
    if op >= OP_EQ() { return val1(g, compare(f, g, op, ty, x, ty_after(f, g, b), y, n)) }
    if ty <= TY_F64() {
        g.m.pos = n
        let y0 = if op == OP_SHL() || op == OP_SHR() { widen(g, ty_after(f, g, b), part(g, y, 0)) } else { part(g, y, 0) }
        return val1(g, ar_bin(f, g, n, op, ty, part(g, x, 0), y0))
    }
    if op == OP_ADD() { return join_text(f, g, n, x, ty, y, ty_after(f, g, b)) }
    ice(f, g, "an operator without a meaning", n)
    return none_of(f, g, ty_of(f, g, n))
}

// One product and something that is added to it or taken from it: rounded once. The shape of the tree decides, nothing else
fn ex_fused(mut f: Front, mut g: Low, n: int, op: int, ty: int, a: int, b: int) -> int {
    let first = is_product(f, g, a)
    let m = if first { a } else { b }
    let before = if first { 0 } else { part(g, ex(f, g, a), 0) }
    let x = part(g, ex(f, g, f.ast.b.d[m]), 0)
    let y = part(g, ex(f, g, f.ast.c.d[m]), 0)
    let c = if first { part(g, ex(f, g, b), 0) } else { before }
    if g.dead == 1 { return none_of(f, g, ty) }
    g.m.pos = n
    return val1(g, put3(g, if op == OP_ADD() { O_FMA() } else if first { O_FMS() } else { O_FNMA() }, num_rty(ty), x, y, c))
}

// a op b with op = OP_EQ to OP_GE, any type: a truth value
fn compare(mut f: Front, mut g: Low, op: int, ty: int, a: int, tb: int, b: int, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if ty <= TY_F64() && ty >= TY_BOOL() && tb == ty { return ar_cmp(g, op, ty, part(g, a, 0), part(g, b, 0)) }
    if op == OP_EQ() { return val_equal(f, g, a, b, ty, n) }
    if op == OP_NE() { return logic_not(g, val_equal(f, g, a, b, ty, n)) }
    // Order: a negative number, 0 or a positive one
    let c = val_order(f, g, a, b, ty, n)
    return icmp(g, op_cond(op), T_I64(), c, num(g, 0))
}

fn ex_un(mut f: Front, mut g: Low, n: int) -> int {
    let op = f.ast.a.d[n]
    let e = f.ast.b.d[n]
    if rk(f.ast.rf.d[n]) == RK_METHOD() { return op_call(f, g, n, e, 0) }
    let ty = ty_after(f, g, e)
    let v = ex(f, g, e)
    if g.dead == 1 { return v }
    if is_lanes(f, ty) { return simd_un(f, g, n, op, ty, v) }
    if op == OP_NOT() && ty == TY_BOOL() { return val1(g, logic_not(g, part(g, v, 0))) }
    // The sign belongs to the constant: the smallest number has no counterpart
    if op == OP_NEG() && f.ast.k.d[e] == N_INT() && f.ast.cv.d[e] == 0 { if is_kst(g, part(g, v, 0)) { if cval(g, part(g, v, 0)) == MIN64() { return v } } }
    if op == OP_NEG() { return val1(g, ar_neg(f, g, n, ty, part(g, v, 0))) }
    return val1(g, ar_inv(g, ty, part(g, v, 0)))
}

// a <= b < c: each operand once, from left to right, and no further than needed
fn ex_chain(mut f: Front, mut g: Low, n: int) -> int {
    let list = f.ast.a.d[n]
    let count = list_len(f.ast, list)
    mut cheap = true
    for i in irange(0, count / 2 + 1) { if !is_cheap(f, list_at(f.ast, list, 2 * i), 0) { cheap = false } }
    let j = if cheap { 0 - 1 } else { join_open(g, row(f, g, TY_BOOL())) }
    let ty = ty_after(f, g, list_at(f.ast, list, 0))
    mut x = ex(f, g, list_at(f.ast, list, 0))
    mut all = 0 - 1
    mut k = 1
    while k < count {
        let e = list_at(f.ast, list, k + 1)
        if changes_runs(g, e) { x = mem_snap(f, g, x, ty, n) }
        let y = ex(f, g, e)
        let c = compare(f, g, list_at(f.ast, list, k), ty, x, ty, y, n)
        if cheap { all = if all < 0 { c } else { iop(g, O_AND(), T_I32(), all, c) } }
        else if k + 2 < count {
            let next = join_open(g, 0)
            let stop = join_open(g, 0)
            edge_pair(g, c, next, stop)
            join_close(g, stop)
            if g.dead == 0 { edge_to(g, j, val1(g, truth(g, false))) }
            join_close(g, next)
        }
        else { all = c }
        x = y
        k += 2
    }
    if cheap { return val1(g, all) }
    edge_to(g, j, val1(g, all))
    return join_close(g, j)
}

fn ex_range(mut f: Front, mut g: Low, n: int) -> int {
    let a = f.ast.a.d[n]
    let b = f.ast.b.d[n]
    let x = if a == 0 { num(g, 0) } else { widen(g, ty_after(f, g, a), part(g, ex(f, g, a), 0)) }
    mut y = if b == 0 { num(g, MAX64()) } else { widen(g, ty_after(f, g, b), part(g, ex(f, g, b), 0)) }
    if f.ast.c.d[n] == 1 { y = ar_exact(f, g, n, OP_ADD(), TY_INT(), y, num(g, 1)) }
    return val2(g, x, y)
}

// ---- structures, tuples, arrays -------------------------------------------------------------------------------------------------------
fn ex_tuple(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    let list = f.ast.a.d[n]
    let p = make_new(f, g, row(f, g, ty), ty, n)
    let w = g.s.w2.n
    for i in irange(0, list_len(f.ast, list)) {
        let e = list_at(f.ast, list, i)
        let v = ex(f, g, e)
        // `(mut self[..i], mut self[i..])` in the library: split_at and pair_mut promise that their places are apart
        if f.ast.k.d[e] == N_MUT() && g.dead == 0 && !fs_own(f, n) { if holder(g, v) >= MT_ALIAS() { mt_apart(g.t, holder(g, v), group_of(g, n)) } }
        let vty = ty_after(f, g, e)
        mut later = false
        if has_entry(f, g, vty, 0) { for q in irange(i + 1, list_len(f.ast, list)) { if arg_changes(f, g, list_at(f.ast, list, q)) { later = true } } }
        make_soon(f, g, p, i, v, vty, n, later)
    }
    make_late(f, g, p, w)
    return make_val(g, p)
}

// Whether every element is a number that is known now
fn lit_numbers(mut f: Front, mut g: Low, list: int, e: int) -> bool {
    if e > TY_F64() || e < TY_BOOL() { return false }
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        mut y = x
        if f.ast.k.d[y] == N_UN() { if f.ast.a.d[y] == OP_NEG() && f.ast.cv.d[y] == 0 { y = f.ast.b.d[y] } }
        let k = f.ast.k.d[y]
        if k != N_INT() && k != N_FLOAT() && k != N_BOOL() && k != N_CHAR() || f.ast.cv.d[y] != 0 { return false }
    }
    return true
}

// The numbers of a list as data of the program: its address, -1 = one of them is not known
fn data_numbers(mut f: Front, mut g: Low, list: int, e: int) -> int {
    let n = list_len(f.ast, list)
    let fm = num_fmt(e)
    let w = g.w.n
    for i in irange(0, n) { ints_push(g.w, real(g, part(g, ex(f, g, list_at(f.ast, list, i)), 0))) }
    mut known = true
    for j in irange(w, g.w.n) { if !is_kst(g, g.w.d[j]) { known = false } }
    if !known || fm == M_F16() || fm == M_BF16() { g.w.n = w ; return 0 - 1 }
    while g.m.bytes.n % 16 != 0 { put(g.m.bytes, 0) }
    let start = g.m.bytes.n
    let size = fmt_size(fm)
    for j in irange(w, w + n) {
        let x = cval(g, g.w.d[j])
        for b in irange(0, size) { put(g.m.bytes, (x >> (8 * b)) & 255) }
    }
    g.w.n = w
    let d = data_name(g, "data$")
    dat_add(g.m, d, 16, start, n * size, 0)
    return addr_of(g, d)
}

fn ex_array(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    let list = f.ast.a.d[n]
    let e = run_elem(f, ty)
    let count = list_len(f.ast, list)
    if ty_kind(f, ty) != K_ARR() { return run_literal(f, g, n, e) }
    if count > 0 && lit_numbers(f, g, list, e) {
        let at = data_numbers(f, g, list, e)
        if at >= 0 {
            let c = val1(g, at)
            hold_set(g, c, mem_static(g, n), 0, WAY_RO() + MF_ADDR())
            return c
        }
    }
    let p = make_new(f, g, row(f, g, ty), ty, n)
    fill_elements(f, g, list, g.s.pl.a.d[p], e, g.s.pl.who.d[p], mt_elem(g.t, 0), n)
    return make_val(g, p)
}

// The elements of a literal go to memory one after the other
fn fill_elements(mut f: Front, mut g: Low, list: int, base: int, e: int, who: int, path: int, n: int) {
    let er = row(f, g, e)
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        let v = ex(f, g, x)
        if g.dead == 0 {
            let q = place_elem(g, base, num(g, i), er, e, 0)
            place_hold(g, q, who, path, 0)
            place_set(f, g, q, v, e, x)
        }
    }
}

// The memory of constants: one variable of the trace for a function
fn mem_static(mut g: Low, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if g.s.stat < 0 { mem_at(g) ; g.s.stat = mt_var(g.t, MK_STATIC(), MC_OWNED(), n, 0) }
    return g.s.stat
}

// [a, b, c] that becomes a list at once
fn list_literal(mut f: Front, mut g: Low, n: int, to: int) -> int {
    let list = f.ast.a.d[n]
    let e = run_elem(f, to)
    let count = list_len(f.ast, list)
    if count == 0 { return list_empty(g) }
    let er = row(f, g, e)
    let size = g.l.r.size.d[er]
    let r = val_new(g, 3)
    part_set(g, r, 1, num(g, count))
    part_set(g, r, 2, num(g, count))
    let x = mem_temp(f, g, to, n)
    let at = if count > 4 && lit_numbers(f, g, list, e) { data_numbers(f, g, list, e) } else { 0 - 1 }
    let reg = mem_new_region(g, x, 0, n)
    if at >= 0 { part_set(g, r, 0, copy_bytes(f, g, reg, at, num(g, count * size))) }
    else {
        let p = mem_alloc(f, g, reg, num(g, count * size))
        fill_elements(f, g, list, p, e, x, mt_elem(g.t, mt_field(g.t, 0, 0)), n)
        part_set(g, r, 0, p)
    }
    hold_set(g, r, x, 0, 0)
    return r
}

// The same where a run is wanted
fn run_literal(mut f: Front, mut g: Low, n: int, e: int) -> int {
    let list = f.ast.a.d[n]
    let count = list_len(f.ast, list)
    if count == 0 { return val2(g, num(g, 16), num(g, 0)) }
    if lit_numbers(f, g, list, e) {
        let at = data_numbers(f, g, list, e)
        if at >= 0 {
            let c = val2(g, at, num(g, count))
            hold_set(g, c, 0 - 1, 0, WAY_RO())
            return c
        }
    }
    let er = row(f, g, e)
    let x = mem_block_var(g, n)
    let b = mem_block(f, g, x, 0, count * g.l.r.size.d[er], g.l.r.align.d[er], n)
    fill_elements(f, g, list, b, e, x, mt_elem(g.t, 0), n)
    let r = val2(g, b, num(g, count))
    hold_set(g, r, x, 0, MF_LOOK())
    return r
}
fn mem_block_var(mut g: Low, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    mem_at(g)
    return mt_temp(g.t, MC_OWNED(), n)
}

// [x; n]
fn ex_repeat(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    let e = run_elem(f, ty)
    let er = row(f, g, e)
    let v = ex(f, g, f.ast.a.d[n])
    if ty_kind(f, ty) == K_ARR() {
        mem_count(f, g, num(g, f.ty.a.d[ty_head(f.ty, f.ty.b.d[ty])]), g.l.r.size.d[er], n)
        if g.dead == 1 { return none_of(f, g, ty) }
        let p = make_new(f, g, row(f, g, ty), ty, n)
        fill_with(f, g, run_seen(f, g, p), v, e, n)
        return make_val(g, p)
    }
    let count = repeat_count(f, g, n)
    if g.dead == 1 { return val_new(g, 2) }
    mem_count(f, g, count, g.l.r.size.d[er], n)
    let x = mem_block_var(g, n)
    let to = mem_array(f, g, mem_new_region(g, x, 0, n), count, g.l.r.size.d[er])
    let r = val2(g, to, count)
    hold_set(g, r, x, 0, MF_LOOK())
    fill_with(f, g, r, v, e, n)
    return r
}

fn list_repeat(mut f: Front, mut g: Low, n: int, to: int) -> int {
    let e = run_elem(f, to)
    let er = row(f, g, e)
    let v = ex(f, g, f.ast.a.d[n])
    let count = repeat_count(f, g, n)
    if g.dead == 1 { return val_new(g, 3) }
    mem_count(f, g, count, g.l.r.size.d[er], n)
    let x = mem_temp(f, g, to, n)
    let room = if is_kst(g, count) && mem_bits(f, g, e) == 0 { mem_list_room(g, x, cval(g, count) * g.l.r.size.d[er], n) } else { mem_new_region(g, x, 0, n) }
    let p = if room < 0 - 1 { 0 - 2 - room } else { mem_array(f, g, room, count, g.l.r.size.d[er]) }
    let seen = val2(g, p, count)
    hold_set(g, seen, x, mt_field(g.t, 0, 0), MF_LOOK())
    fill_with(f, g, seen, v, e, n)
    let r = val_new(g, 3)
    part_set(g, r, 0, p)
    part_set(g, r, 1, count)
    part_set(g, r, 2, if room < 0 - 1 { num(g, 0) } else { count })
    hold_set(g, r, x, 0, 0)
    return r
}

// Every element of the run becomes the value v; bytes that are all the same at once
fn fill_with(mut f: Front, mut g: Low, run: int, v: int, e: int, n: int) {
    let er = row(f, g, e)
    let size = g.l.r.size.d[er]
    if g.dead == 1 || size == 0 { return }
    let count = real(g, part(g, run, 1))
    if lay_parts(g, er) == 1 && g.l.r.mem.d[er] == 0 {
        let x = real(g, part(g, v, 0))
        let known = is_kst(g, x)
        let b = if known { one_byte(cval(g, x), size) } else if size == 1 { 0 } else { 0 - 2 }
        if b >= 0 {
            let byte = if known { num(g, b) } else { refit(g, x, T_I64()) }
            emit(g.m, O_MFILL(), T_NONE(), real(g, part(g, run, 0)), byte, real(g, iop(g, O_MUL(), T_I64(), count, num(g, size))), 0, 0)
            return
        }
    }
    let c = count_open(g, num(g, 0), count, g.w.n)
    place_set(f, g, run_place(f, g, run, e, count_at(g, c)), v, e, n)
    count_close(g, c)
}

// The byte a number of `size` bytes consists of, -2 = they differ
fn one_byte(x: int, size: int) -> int {
    let b = x & 255
    for i in irange(1, size) { if ((x >> (8 * i)) & 255) != b { return 0 - 2 } }
    return b
}
