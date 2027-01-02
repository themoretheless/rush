// Operations of the compiler (@builtin of the library): raw memory, bits, machine arithmetic. docs/front.md section 4

// The value of operation b with the arguments of record c, which is taken off
fn prim_go(mut f: Front, mut g: Low, n: int, b: int, c: int) -> int {
    let rty = cl_result(f, g, c)
    let np = cl_np(g, c)
    g.m.pos = n
    for i in irange(0, np) { if cl_kind(g, c, i) != 2 && ty_kind(f, cl_ty(g, c, i)) == K_PTR() { raw_read(g, cl_get(g, c, i)) } }
    if g.dead == 1 { g.s.ar.n = c ; return none_of(f, g, rty) }
    mut r = 0
    if is_simd_prim(b) { r = prim_simd(f, g, n, b, c, rty) }
    else if np > 0 && b >= B_SQRT() && b <= B_FMAX() && is_lanes(f, cl_ty(g, c, 0)) || np > 0 && b == B_ROUND_EVEN() && is_lanes(f, cl_ty(g, c, 0)) { r = simd_more(f, g, n, simd_named(b), c, rty) }
    else if b <= B_REGION_OF() || b == B_STORE_FREE() || b == B_TAKE() || b == B_TOUCH() { r = prim_memory(f, g, n, b, c, rty) }
    else if b <= B_TAG() || b >= B_PART() && b <= B_TEXT_PART() { r = prim_value(f, g, n, b, c, rty) }
    else if b <= B_BITS() { r = val1(g, prim_bits(f, g, n, b, cl_ty(g, c, 0), rty, cl_num(g, c, 0), if np > 1 { cl_num(g, c, 1) } else { 0 - 1 })) }
    else if b <= B_FMAX() && b >= B_SQRT() || b == B_ROUND_EVEN() { r = val1(g, prim_float(g, b, cl_ty(g, c, 0), c)) }
    else if b == B_CLOSE() || b >= B_JOIN() && b <= B_A_PTR() { r = prim_shared(f, g, n, b, c, rty) }
    else if b == B_NUMBER() { r = prim_number(f, g, n, c, rty) }
    else if b >= B_C_AT() && b <= B_C_SIZE() { r = prim_columns(f, g, n, b, c, rty) }
    else { r = prim_rest(f, g, n, b, c, rty) }
    g.s.ar.n = c
    if g.dead == 1 { return none_of(f, g, rty) }
    return r
}

// ---- raw memory ----------------------------------------------------------------------------------------------------------
// The elements behind an address belong to the place that holds the address
fn ptr_place(mut f: Front, mut g: Low, v: int, ty: int, i: int) -> int {
    lent_seen(g, v)
    let e = ty_head(f.ty, f.ty.a.d[ty])
    let p = place_elem(g, part(g, v, 0), i, row(f, g, e), e, hold_way(g, v))
    let who = holder(g, v)
    let way = hold_way(g, v)
    if who < 0 { place_hold(g, p, who, 0, way_keep(way)) ; return p }
    if (way & MF_THRU()) != 0 { place_hold(g, p, who, hold_path(g, v), way) }
    else { place_hold(g, p, who, mt_elem(g.t, hold_path(g, v)), way & 0 - 1 - MF_LOOK()) }
    return p
}

fn elem_size(mut f: Front, mut g: Low, pty: int) -> int { return row_of_size(f, g, ty_head(f.ty, f.ty.a.d[pty])) }
fn cl_num(g: Low, c: int, i: int) -> int { return part(g, cl_get(g, c, i), 0) }
fn cl_int(mut g: Low, c: int, i: int) -> int { return widen(g, cl_ty(g, c, i), cl_num(g, c, i)) }

fn prim_memory(mut f: Front, mut g: Low, n: int, b: int, c: int, rty: int) -> int {
    let ty = cl_ty(g, c, 0)
    if b == B_REGION_OF() { return region_of_place(g, cl_get(g, c, 0), n) }
    if b == B_TOUCH() { mem_write(g, cl_get(g, c, 0), MF_BELOW(), n) ; return no_val() }
    let v = cl_get(g, c, 0)
    if b == B_EMPTY() { return val1(g, num(g, 16)) }
    if b == B_LOAD() && simd_partly(f, rty) {
        let from = ptr_place(f, g, v, ty, cl_int(g, c, 1))
        mem_use_place(g, from, n)
        return simd_read(f, g, rty, place_addr(g, from))
    }
    if b == B_LOAD() {
        g.s.me.fresh = place_get(f, g, ptr_place(f, g, v, ty, cl_int(g, c, 1)), n)
        return g.s.me.fresh
    }
    if b == B_TAKE() {
        let q = ptr_place(f, g, v, ty, cl_int(g, c, 1))
        g.s.pl.way.d[q] = bor(g.s.pl.way.d[q], MF_OUT())
        g.s.me.fresh = place_get(f, g, q, n)
        return g.s.me.fresh
    }
    if b == B_STORE() || b == B_STORE_FREE() {
        let q = ptr_place(f, g, v, ty, cl_int(g, c, 1))
        if b == B_STORE_FREE() { g.s.pl.fl.d[q] = bor(g.s.pl.fl.d[q], MF_FREE()) }
        if simd_partly(f, g.s.pl.ty.d[q]) { mem_write(g, q, 0, n) ; simd_write(f, g, g.s.pl.ty.d[q], place_addr(g, q), cl_get(g, c, 2)) ; return no_val() }
        place_set(f, g, q, cl_get(g, c, 2), g.s.pl.ty.d[q], n)
        return no_val()
    }
    if b == B_AT() {
        let q = ptr_place(f, g, v, ty, cl_int(g, c, 1))
        let r = val1(g, place_addr(g, q))
        hold_set(g, r, g.s.pl.who.d[q], g.s.pl.path.d[q], g.s.pl.way.d[q])
        return r
    }
    if b == B_ADD() || b == B_SUB() {
        let size = elem_size(f, g, ty)
        let other = cl_ty(g, c, 1)
        if ty_kind(f, other) == K_PTR() {
            // Without a rest, so a shift is a division
            let far = iop(g, O_SUB(), T_I64(), part(g, v, 0), cl_num(g, c, 1))
            mut shift = 0
            while shift < 20 && (1 << shift) < size { shift += 1 }
            return val1(g, if (1 << shift) == max2(size, 1) { iop(g, O_SAR(), T_I64(), far, num(g, shift)) } else { iop(g, O_SDIV(), T_I64(), far, num(g, size)) })
        }
        let by = iop(g, O_MUL(), T_I64(), cl_int(g, c, 1), num(g, size))
        let r = val1(g, iop(g, if b == B_ADD() { O_ADD() } else { O_SUB() }, T_I64(), part(g, v, 0), by))
        hold_as(g, r, v)
        return r
    }
    if b == B_PTR_OF() { return ptr_of(f, g, c, n) }
    if b == B_CAST() { let r = val1(g, part(g, v, 0)) ; hold_as(g, r, v) ; return r }
    if b == B_ALLOC() {
        // `fit` of the library has tested the count
        return val1(g, mem_array(f, g, part(g, v, 0), cl_int(g, c, 1), elem_size(f, g, rty)))
    }
    return prim_move(f, g, n, b, c)
}

// The address of a place. A variable in registers has none
fn ptr_of(mut f: Front, mut g: Low, c: int, n: int) -> int {
    let q = cl_get(g, c, 0)
    if cl_kind(g, c, 0) != 2 { ice(f, g, "the address of a value", n) ; return val1(g, num(g, 16)) }
    if g.s.pl.k.d[q] != PW_MEM() && !place_mem(g, q) { ice(f, g, "the address of a variable in registers", n) ; return val1(g, num(g, 16)) }
    let r = val1(g, place_addr(g, q))
    hold_set(g, r, g.s.pl.who.d[q], g.s.pl.path.d[q], bor(g.s.pl.way.d[q], MF_THRU()))
    return r
}

// give, copy, move, fill: blocks of memory. The library says with mem.touch when somebody can see that they change
fn prim_move(mut f: Front, mut g: Low, n: int, b: int, c: int) -> int {
    if b == B_GIVE() {
        region_give(g, cl_num(g, c, 0), cl_num(g, c, 1), iop(g, O_MUL(), T_I64(), cl_int(g, c, 2), num(g, elem_size(f, g, cl_ty(g, c, 1)))))
        return no_val()
    }
    let bytes = real(g, iop(g, O_MUL(), T_I64(), cl_int(g, c, 2), num(g, elem_size(f, g, cl_ty(g, c, 0)))))
    let to = real(g, cl_num(g, c, 0))
    if b == B_FILL() {
        emit(g.m, O_MFILL(), T_NONE(), to, real(g, refit(g, cl_num(g, c, 1), T_I64())), bytes, 0, 0)
        return no_val()
    }
    let v = cl_get(g, c, 1)
    mem_use_place(g, ptr_place(f, g, v, cl_ty(g, c, 1), num(g, 0)), n)
    // Areas may overlap
    emit(g.m, O_MCOPY(), T_NONE(), to, real(g, part(g, v, 0)), bytes, 0, 0)
    return no_val()
}

// Where a container takes its memory from when it grows, and whether its old buffer may go back
fn region_of_place(mut g: Low, q: int, n: int) -> int {
    let who = g.s.pl.who.d[q]
    mut reg = 0 - 1
    mut give = false
    if who >= 0 {
        raw_change(g, who, g.s.pl.path.d[q], g.s.pl.way.d[q])
        mem_at(g)
        let s = mt_append(g.t, who, g.s.pl.path.d[q], n)
        if mem_answers(g) {
            reg = region_place(g, mt_region(g.t, s), q)
            give = mt_give(g.t, s)
        }
    }
    return val2(g, if reg < 0 { region_place(g, MR_TASK(), q) } else { reg }, truth(g, give))
}

// ---- runs, texts, sizes, whole values --------------------------------------------------------------------------------------------
fn prim_value(mut f: Front, mut g: Low, n: int, b: int, c: int, rty: int) -> int {
    let t1 = if cl_args(g, c) == 0 { 0 } else { ty_head(f.ty, tl_at(f.ty, cl_args(g, c), 0)) }
    if b == B_SIZE_OF() { return val1(g, num(g, row_of_size(f, g, t1))) }
    if b == B_ALIGN_OF() { return val1(g, num(g, row_of_align(f, g, t1))) }
    if b == B_OWNED() { return val1(g, truth(g, (mem_bits(f, g, t1) & MV_OWN()) != 0)) }
    if b == B_ZERO() { return zero_value(f, g, rty, n) }
    let v = cl_get(g, c, 0)
    let ty = cl_ty(g, c, 0)
    if b == B_RUN() || b == B_MRUN() || b == B_TEXT() {
        lent_seen(g, v)
        let r = val2(g, part(g, v, 0), cl_int(g, c, 1))
        let way = hold_way(g, v)
        hold_set(g, r, holder(g, v), hold_path(g, v), if (way & MF_THRU()) != 0 || holder(g, v) < 0 { way } else { bor(way, MF_LOOK()) })
        return r
    }
    if b == B_RUN_PTR() || b == B_TEXT_PTR() {
        let r = val1(g, part(g, v, 0))
        let way = hold_way(g, v)
        hold_set(g, r, holder(g, v), hold_path(g, v), if (way & MF_LOOK()) != 0 || holder(g, v) < 0 { way } else { bor(way, MF_THRU()) })
        return r
    }
    if b == B_LEN() || b == B_TEXT_LEN() { return val1(g, part(g, v, 1)) }
    if b == B_PART() || b == B_MPART() || b == B_TEXT_PART() {
        let r = val2(g, run_address(f, g, v, run_elem(f, ty), cl_int(g, c, 1)), cl_int(g, c, 2))
        hold_set(g, r, holder(g, v), hold_path(g, v), bor(hold_way(g, v), MF_PART()))
        return r
    }
    if b == B_COPY_TO() { return copy_value(f, g, v, ty, MH_DEEP(), cl_num(g, c, 1), n) }
    if b == B_GIVE_VALUE() { return no_val() }
    if b == B_TAG() { return val1(g, enum_index(f, g, place_val(g, v, row(f, g, ty), ty))) }
    ice(f, g, "an operation of the compiler that is not finished", n)
    return none_of(f, g, rty)
}

// A value whose bytes are 0
fn zero_value(mut f: Front, mut g: Low, ty: int, n: int) -> int {
    let r = row(f, g, ty)
    if g.l.r.mem.d[r] == 1 {
        let p = make_new(f, g, r, ty, n)
        if g.dead == 0 { emit(g.m, O_MFILL(), T_NONE(), g.s.pl.a.d[p], num(g, 0), num(g, g.l.r.size.d[r]), 0, 0) }
        return make_val(g, p)
    }
    let v = val_new(g, lay_parts(g, r))
    for i in irange(0, lay_parts(g, r)) { part_set(g, v, i, kst(g, g.l.st.d[g.l.r.at.d[r] + i], 0)) }
    return v
}

// The number of the variant at p, counted from 0
fn enum_index(mut f: Front, mut g: Low, p: int) -> int {
    let r = g.s.pl.row.d[p]
    let nv = g.l.r.nf.d[r]
    let tag = tag_part(g, p)
    mut same = g.l.r.kind.d[r] != LK_NICHE()
    for i in irange(0, nv) { if g.l.v.tag.d[g.l.r.fs.d[r] + i] != i { same = false } }
    if same || g.dead == 1 { return tag }
    mut x = num(g, nv - 1)
    for i in irange(0, nv - 1) { x = choose(g, is_variant(g, p, nv - 2 - i), num(g, nv - 2 - i), x) }
    return x
}

// ---- integers ------------------------------------------------------------------------------------------------------------------------
fn width_mask(mut g: Low, x: int, w: int) -> int { if w == 64 { return x } ; return iop(g, O_AND(), T_I64(), x, num(g, low_mask(w))) }

fn prim_bits(mut f: Front, mut g: Low, n: int, b: int, ty: int, to: int, a: int, a2: int) -> int {
    if b == B_WRAP() {
        if is_float_ty(ty) { return wrap_to(g, to, put_conv(g, O_FTOSI(), T_I64(), float_to_float(g, ty, TY_F64(), a), T_F64())) }
        return wrap_to(g, to, widen(g, ty, a))
    }
    if b == B_SAT() { return sat_to(g, ty, to, a) }
    if b == B_BITS() {
        if number_bits(ty) != number_bits(to) && number_bits(ty) != 0 && number_bits(to) != 0 && g.dead == 0 { bits_differ(f, g, n, ty, to) }
        return bits_as(g, ty, to, a)
    }
    if b == B_MULHI() { return iop(g, if ty == TY_U64() { O_UMULH() } else { O_SMULH() }, T_I64(), a, a2) }
    let w = int_bits(ty)
    let x = width_mask(g, widen(g, ty, a), w)
    if b == B_POPCOUNT() { return iun(g, O_POPCNT(), T_I64(), x) }
    if b == B_CLZ() { return iop(g, O_SUB(), T_I64(), iun(g, O_CLZ(), T_I64(), x), num(g, 64 - w)) }
    if b == B_CTZ() { return iun(g, O_CTZ(), T_I64(), if w == 64 { x } else { iop(g, O_OR(), T_I64(), x, num(g, 1 << w)) }) }
    if b == B_BSWAP() { return wrap_to(g, to, iop(g, O_SHR(), T_I64(), iun(g, O_BSWAP(), T_I64(), x), num(g, 64 - w))) }
    if b == B_ROTR() {
        let k = iop(g, O_AND(), T_I64(), a2, num(g, w - 1))
        if w == 64 { return iop(g, O_ROR(), T_I64(), x, k) }
        if w == 32 { return iop(g, O_ROR(), T_I32(), iun(g, O_TRUNC(), T_I32(), x), iun(g, O_TRUNC(), T_I32(), k)) }
        // The number twice: what is shifted out below stands above
        return wrap_to(g, to, iop(g, O_SHR(), T_I64(), iop(g, O_OR(), T_I64(), x, iop(g, O_SHL(), T_I64(), x, num(g, w))), k))
    }
    ice(f, g, "an operation on bits that is not finished", n)
    return num(g, 0)
}

// The nearest number of type `to`; NaN gives 0
fn sat_to(mut g: Low, ty: int, to: int, a: int) -> int {
    if is_float_ty(ty) {
        let x = float_to_float(g, ty, TY_F64(), a)
        if to == TY_U64() { return put_conv(g, O_FTOUI(), T_I64(), x, T_F64()) }
        return clamp_to(g, to, put_conv(g, O_FTOSI(), T_I64(), x, T_F64()))
    }
    let x = widen(g, ty, a)
    if ty == TY_U64() && to != TY_U64() { return wrap_to(g, to, iop(g, O_UMIN(), T_I64(), x, num(g, ty_max(to)))) }
    if to == TY_U64() { return if ty == TY_U64() { x } else { iop(g, O_SMAX(), T_I64(), x, num(g, 0)) } }
    return clamp_to(g, to, x)
}

// The checker cannot know the size of a type parameter
// The number of an enum value, for Level.from_int
fn prim_number(mut f: Front, mut g: Low, n: int, c: int, rty: int) -> int {
    let t = cl_ty(g, c, 0)
    mut fits = is_enum_ty(f, t)
    if fits { for i in irange(0, info(f, f.ty.a.d[t], I_NFIELDS())) { if f.de.pool.d[variant_rec(f, f.ty.a.d[t], i) + VI_NFIELDS()] != 0 { fits = false } } }
    if !fits {
        let x = low_err(f, g, 328, n)
        tell_ty(f, t)
        say(f, " is not made from a number: `from_int` belongs to enums whose variants have no parts")
        why(f, x, f.ast.at.d[n])
        say(f, "a number type converts with its name: `int(x)`, `T.from_bits(x)`")
        g.dead = 1
        return none_of(f, g, rty)
    }
    return val1(g, num_conv(f, g, n, TY_INT(), TY_INT(), enum_number(f, g, cl_get(g, c, 0), t)))
}
fn bits_differ(mut f: Front, mut g: Low, n: int, from: int, to: int) {
    let x = low_err(f, g, 328, n)
    tell_ty(f, from)
    say(f, " has ")
    say_int(f, number_bits(from))
    say(f, " bits, ")
    tell_ty(f, to)
    say(f, " has ")
    say_int(f, number_bits(to))
    why(f, x, f.ast.at.d[n])
    say(f, "every bit is kept, so both types have the same size; `if const size_of<T>() == 8 { … }` tells the sizes of T apart")
}
fn bits_as(mut g: Low, ty: int, to: int, a: int) -> int {
    if is_float_ty(ty) == is_float_ty(to) { return if is_float_ty(ty) { a } else { wrap_to(g, to, widen(g, ty, a)) } }
    if ty == TY_F16() || ty == TY_BF16() || to == TY_F16() || to == TY_BF16() {
        // Two bytes: through memory
        let s = slot_new(g, 8, 8)
        put_store(g, s, 0 - 1, 0, num_fmt(ty), a)
        return put_load(g, num_rty(to), s, 0 - 1, 0, num_fmt(to))
    }
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    if is_kst(g, x) { return kst(g, num_rty(to), cval(g, x)) }
    return put_conv(g, O_BITS(), num_rty(to), x, num_rty(ty))
}

// ---- floats -----------------------------------------------------------------------------------------------------------------------------
fn prim_float(mut g: Low, b: int, ty: int, c: int) -> int {
    let rt = num_rty(ty)
    let x = cl_num(g, c, 0)
    if b == B_SQRT() { return put1(g, O_FSQRT(), rt, x) }
    if b == B_FLOOR() { return put1(g, O_FFLOOR(), rt, x) }
    if b == B_CEIL() { return put1(g, O_FCEIL(), rt, x) }
    if b == B_TRUNC() { return put1(g, O_FTRUNC(), rt, x) }
    if b == B_ROUND_EVEN() { return put1(g, O_FROUND(), rt, x) }
    if b == B_ROUND() {
        // Halves away from zero: what trunc cut off decides
        if g.dead == 1 { return 0 - 1 }
        let t = put1(g, O_FTRUNC(), rt, x)
        let cut = put1(g, O_FABS(), rt, put2(g, O_FSUB(), rt, x, t))
        let one = if rt == T_F64() { pow2_bits(0, false) } else { 127 << 23 }
        let half = if rt == T_F64() { pow2_bits(0 - 1, false) } else { 126 << 23 }
        let sign = if rt == T_F64() { 1 << 63 } else { 1 << 31 }
        let away = put2(g, O_FADD(), rt, t, choose(g, icmp(g, C_LT(), rt, x, kst(g, rt, 0)), kst(g, rt, one ^ sign), kst(g, rt, one)))
        return choose(g, icmp(g, C_GE(), rt, cut, kst(g, rt, half)), away, t)
    }
    if b == B_FABS() { return put1(g, O_FABS(), rt, x) }
    if b == B_FMA() { return put3(g, O_FMA(), rt, x, cl_num(g, c, 1), cl_num(g, c, 2)) }
    return put2(g, if b == B_FMIN() { O_FMIN() } else { O_FMAX() }, rt, x, cl_num(g, c, 1))
}

// ---- the rest ---------------------------------------------------------------------------------------------------------------------------
fn prim_rest(mut f: Front, mut g: Low, n: int, b: int, c: int, rty: int) -> int {
    if b == B_CMP() { return val1(g, num_order(g, cl_ty(g, c, 0), cl_num(g, c, 0), cl_num(g, c, 1))) }
    if b == B_HERE() { return here_text(f, g, n) }
    if b == B_PLAIN() {
        let bits = mem_bits(f, g, ty_head(f.ty, tl_at(f.ty, cl_args(g, c), 0)))
        // An older library has no argument and always requires plain bits.
        if bits == 0 { return val1(g, truth(g, true)) }
        if (bits & MV_RES()) != 0 || cl_np(g, c) == 0 { return val1(g, truth(g, false)) }
        return val1(g, cl_num(g, c, 0))
    }
    if b == B_RING_HINT() { return val1(g, ring_hint(f, g)) }
    if b == B_CELLS() { cells_room(f, g, ty_head(f.ty, tl_at(f.ty, cl_args(g, c), 0)), cl_int(g, c, 0)) ; return no_val() }
    if b == B_COMPUTING() { return val1(g, truth(g, g.s.ext.consts.run == 1)) }
    if b == B_TYPE_NAME() {
        mut t = bytes_new(32)
        put_title(t, f, ty_head(f.ty, tl_at(f.ty, cl_args(g, c), 0)))
        return text_const(g, t, 0, t.n)
    }
    if b == B_STOP() {
        let k = real(g, cl_num(g, c, 0))
        fail_text(f, g, if is_kst(g, k) { cval(g, k) } else { K_OTHER() }, cl_get(g, c, 1), n)
        return no_val()
    }
    if b == B_OWN_EQ() {
        g.s.me.stamp += 1
        return val1(g, truth(g, eq_inside(f, g, tl_at(f.ty, cl_args(g, c), 0), 0)))
    }
    ice(f, g, "an operation of the compiler that is not finished", n)
    return none_of(f, g, rty)
}

// Negative, 0 or positive. Floats: -0.0 in front of 0.0, NaN behind everything
fn num_order(mut g: Low, ty: int, a: int, b: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if is_float_ty(ty) { return num_order(g, TY_INT(), float_key(g, ty, a), float_key(g, ty, b)) }
    let hi = iun(g, O_ZEXT(), T_I64(), ar_cmp(g, OP_GT(), ty, a, b))
    return iop(g, O_SUB(), T_I64(), hi, iun(g, O_ZEXT(), T_I64(), ar_cmp(g, OP_LT(), ty, a, b)))
}
fn float_key(mut g: Low, ty: int, a: int) -> int {
    let x = float_to_float(g, ty, TY_F64(), a)
    let i = put_conv(g, O_BITS(), T_I64(), x, T_F64())
    let k = iop(g, O_XOR(), T_I64(), i, iop(g, O_SHR(), T_I64(), iop(g, O_SAR(), T_I64(), i, num(g, 63)), num(g, 1)))
    return choose(g, icmp(g, C_EQ(), T_F64(), x, x), k, num(g, MAX64()))
}

// The place in the text of the program that the author means: the call around a default
fn here_text(mut f: Front, mut g: Low, n: int) -> int {
    let at = f.ast.at.d[node_seen(f, g, n)]
    let l = line_row(f, at)
    let i = file_of(f, at)
    mut t = bytes_new(64)
    put_name(t, f.nm, f.src.names.d[i])
    put(t, 58)
    put_int(t, l - f.src.lf.d[i] + 1)
    return text_const(g, t, 0, t.n)
}
