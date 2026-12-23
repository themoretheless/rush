// Texts that are put together: f"..", a + b, s += t. What a value looks like as text is written in the library (trait Show).

// The text f".." begins as an empty String that grows; `ex` turns it into a String at once when that is wanted
fn ex_ftext(mut f: Front, mut g: Low, n: int) -> int {
    return string_seen(g, ftext_string(f, g, n))
}
// The String at w as a str
fn string_seen(mut g: Low, w: int) -> int {
    if g.dead == 1 { return val2(g, 0 - 1, 0 - 1) }
    let v = place_read(g, w)
    let r = val2(g, part(g, v, 0), part(g, v, 1))
    let who = g.s.pl.who.d[w]
    if who >= 0 { hold_set(g, r, who, mt_field(g.t, 0, 0), MF_LOOK()) }
    return r
}

// A character where a text is wanted
fn char_text(mut f: Front, mut g: Low, v: int, n: int) -> int {
    let c = real(g, part(g, v, 0))
    if is_kst(g, c) {
        mut t = bytes_new(8)
        put_utf8(t, cval(g, c))
        return text_const(g, t, 0, t.n)
    }
    let w = temp_place(f, g, list_empty(g), ty_make(f.ty, K_NOM(), lang_of(f, LANG_STRING()), 0), n)
    char_add(f, g, w, c, n)
    return string_seen(g, w)
}

// The place of a String with the text. All values are there before the first piece of the text is written
fn ftext_string(mut f: Front, mut g: Low, n: int) -> int {
    let list = f.ast.a.d[n]
    let at = g.s.w2.n
    ftext_values(f, g, list)
    let sty = ty_make(f.ty, K_NOM(), lang_of(f, LANG_STRING()), 0)
    let w = temp_place(f, g, list_empty(g), sty, n)
    ftext_pieces(f, g, w, list, at, n)
    return w
}
// The pieces behind the String at w; the values stand in g.s.w2 from `at` on
fn ftext_pieces(mut f: Front, mut g: Low, w: int, list: int, at: int, n: int) {
    mut k = at
    for i in irange(0, list_len(f.ast, list)) {
        let p = list_at(f.ast, list, i)
        if g.dead == 0 {
            if f.ast.k.d[p] != N_FMT() { text_add(f, g, w, ex_text(f, g, p), TY_STR(), n) }
            else { ftext_part(f, g, w, p, k) ; k += 3 }
        }
    }
    g.s.w2.n = at
}

// s += f"{x}\n": can the pieces go behind s at once, without a text of their own? Only when no value refers to memory, which could be that of s
fn ftext_plain(mut f: Front, mut g: Low, n: int) -> bool {
    if f.ast.k.d[n] != N_FSTR() { return false }
    let list = f.ast.a.d[n]
    for i in irange(0, list_len(f.ast, list)) {
        let p = list_at(f.ast, list, i)
        if f.ast.k.d[p] == N_FMT() { if mem_bits(f, g, ty_after(f, g, f.ast.a.d[p])) != 0 { return false } }
    }
    return true
}

// The values of the parts in g.s.w2, three for each: what is shown, width and digits (0 = not given). One that a later expression may
// change is kept as it is now
fn ftext_values(mut f: Front, mut g: Low, list: int) {
    mut last = 0 - 1
    for i in irange(0, list_len(f.ast, list)) { if changes_runs(g, list_at(f.ast, list, i)) { last = i } }
    for j in irange(0, list_len(f.ast, list)) {
        let p = list_at(f.ast, list, j)
        if g.dead == 0 && f.ast.k.d[p] == N_FMT() {
            let x = f.ast.a.d[p]
            let r = f.ast.b.d[p]
            mut v = ex(f, g, x)
            let w = if r == 0 { 0 } else { f.ast.pool.d[r + F_WIDTH()] }
            let d = if r == 0 { 0 } else { f.ast.pool.d[r + F_PREC()] }
            if j < last || (w != 0 && changes_runs(g, w)) || (d != 0 && changes_runs(g, d)) { v = mem_snap(f, g, v, ty_after(f, g, x), x) }
            ints_push(g.s.w2, v)
            let v1 = if w != 0 { ex(f, g, w) } else { 0 }
            ints_push(g.s.w2, v1)
            let v2 = if d != 0 { ex(f, g, d) } else { 0 }
            ints_push(g.s.w2, v2)
        }
    }
}

// Part p, whose values stand in g.s.w2 from k on, behind the String at w
fn ftext_part(mut f: Front, mut g: Low, w: int, p: int, k: int) {
    let x = f.ast.a.d[p]
    let v = g.s.w2.d[k]
    let ty = ty_after(f, g, x)
    if g.dead == 1 { return }
    let r = f.ast.b.d[p]
    mut plain = r == 0
    if r != 0 {
        // {x=}: the source of the expression and the sign stand in front of the value
        let echo = f.ast.pool.d[r + F_ECHO()]
        if echo != 0 { text_add(f, g, w, text_const(g, f.src.text, f.ast.at.d[p] + 1, echo - f.ast.at.d[p] - 1), TY_STR(), p) }
        plain = !has_format(f, r)
    }
    if plain && (is_text_ty(f, ty) || ty == TY_CHAR()) { text_add(f, g, w, v, ty, p) ; return }
    let source = !plain && only_kind(f, r) == 63
    let to = trait_member(f, g, LANG_SHOW(), if plain { "show" } else if source { "show_source" } else { "show_with" }, tl_one(f.ty, ty))
    if to <= 0 { ice(f, g, "a type without a text", p) ; return }
    let c = cl_open(f, g, to, g.s.real, p)
    cl_val(f, g, c, 0, v, ty, x)
    cl_place(g, c, 1, w, p)
    if !plain && !source {
        let fty = ty_make(f.ty, K_NOM(), lang_of(f, LANG_FORMAT()), 0)
        cl_val(f, g, c, 2, format_value(f, g, r, fty, k, p), fty, p)
    }
    cl_go(f, g, c, 0)
}

// Is there more than {x=}?
fn has_format(f: Front, r: int) -> bool {
    for i in irange(0, F_SIZE()) { if i != F_ECHO() && f.ast.pool.d[r + i] != 0 { return true } }
    return false
}

// The kind when record r asks for nothing else
fn only_kind(f: Front, r: int) -> int {
    for i in irange(0, F_SIZE()) { if i != F_ECHO() && i != F_KIND() && f.ast.pool.d[r + i] != 0 { return 0 } }
    return f.ast.pool.d[r + F_KIND()]
}

// The structure Format with the wishes of record r
fn format_value(mut f: Front, mut g: Low, r: int, ty: int, k: int, n: int) -> int {
    let p = make_new(f, g, row(f, g, ty), ty, n)
    let fill = f.ast.pool.d[r + F_FILL()]
    format_field(f, g, p, "fill", if fill == 0 { 32 } else { fill }, 0)
    format_field(f, g, p, "side", f.ast.pool.d[r + F_ALIGN()], 0)
    format_field(f, g, p, "sign", f.ast.pool.d[r + F_SIGN()], 0)
    format_field(f, g, p, "width", 0, g.s.w2.d[k + 1])
    format_field(f, g, p, "digits", 0 - 1, g.s.w2.d[k + 2])
    format_field(f, g, p, "kind", f.ast.pool.d[r + F_KIND()], 0)
    format_field(f, g, p, "zero", f.ast.pool.d[r + F_ZERO()], 0)
    format_field(f, g, p, "group", f.ast.pool.d[r + F_GROUP()], 0)
    format_field(f, g, p, "prefix", f.ast.pool.d[r + F_PREFIX()], 0)
    format_field(f, g, p, "inner", 0, 0)
    return place_read(g, p)
}
// One field: the value x when there is one, otherwise the number v
fn format_field(mut f: Front, mut g: Low, p: int, name: str, v: int, x: int) {
    let i = field_find(f, f.ty.a.d[g.s.pl.ty.d[p]], name_of_str(f.nm, name))
    if i < 0 { ice(f, g, "Format lacks a field", g.m.pos) ; return }
    let ty = g.l.f.ty.d[g.l.r.fs.d[g.s.pl.row.d[p]] + i]
    make_field(f, g, p, i, if x != 0 { x } else { val1(g, num(g, v)) }, ty, g.m.pos)
}

// The text v (str, String or char) behind the String at q
fn text_add(mut f: Front, mut g: Low, q: int, v: int, ty: int, n: int) {
    if g.dead == 1 { return }
    if ty == TY_CHAR() { char_add(f, g, q, part(g, v, 0), n) ; return }
    let len = real(g, part(g, v, 1))
    if is_kst(g, len) { if cval(g, len) == 0 { return } }
    let at = text_room(f, g, q, len, n)
    // The text may be a part of this String: it still looks at the old buffer
    mem_use(g, v, n)
    if g.dead == 0 { emit(g.m, O_MCOPY(), T_NONE(), at, real(g, part(g, v, 0)), len, 0, 0) }
}

// Room for n more bytes behind the String at q, whose length counts them from now on: their address
fn text_room(mut f: Front, mut g: Low, q: int, n: int, node: int) -> int {
    let p = part_place(f, g, q, 0)
    let used = real(g, place_part(g, part_place(f, g, q, 1), 0))
    let cap = real(g, place_part(g, part_place(f, g, q, 2), 0))
    let to = iop(g, O_ADD(), T_I64(), used, n)
    let base = cur_new(g, 1)
    cur_set(g, base, place_part(g, p, 0))
    let done = join_open(g, 0)
    let more = join_open(g, 0)
    edge_pair(g, icmp(g, C_LE(), T_I64(), to, cap), done, more)
    join_close(g, more)
    if g.dead == 0 {
        let home = region_of_place(g, q, node)
        let c = cl_open(f, g, lib_fn(f, g, LF_GROW()), tl_one(f.ty, TY_U8()), node)
        cl_val(f, g, c, 0, home, 0, node)
        cl_val(f, g, c, 1, val1(g, place_part(g, p, 0)), 0, node)
        cl_val(f, g, c, 2, val1(g, used), 0, node)
        cl_val(f, g, c, 3, val1(g, cap), 0, node)
        cl_val(f, g, c, 4, val1(g, n), 0, node)
        let r = cl_go(f, g, c, 0 - 1)
        if g.dead == 0 {
            place_put(g, p, val1(g, part(g, r, 0)))
            place_put(g, part_place(f, g, q, 2), val1(g, part(g, r, 1)))
            cur_set(g, base, part(g, r, 0))
        }
        edge_to(g, done, no_val())
    }
    join_close(g, done)
    place_put(g, part_place(f, g, q, 1), val1(g, to))
    return iop(g, O_ADD(), T_I64(), g.cur.d[base], used)
}

// A character as one to four bytes
fn char_add(mut f: Front, mut g: Low, q: int, c0: int, n: int) {
    let c = widen(g, TY_CHAR(), c0)
    if g.dead == 1 { return }
    let done = join_open(g, 0)
    let one = join_open(g, 0)
    let more = join_open(g, 0)
    edge_pair(g, icmp(g, C_LT(), T_I64(), c, num(g, 128)), one, more)
    join_close(g, one)
    if g.dead == 0 {
        put_store(g, text_room(f, g, q, num(g, 1), n), 0 - 1, 0, M_U8(), c)
        edge_to(g, done, no_val())
    }
    join_close(g, more)
    if g.dead == 0 {
        // Two bytes from 0x80 on, three from 0x800, four from 0x10000
        let b3 = iun(g, O_ZEXT(), T_I64(), icmp(g, C_GE(), T_I64(), c, num(g, 2048)))
        let b4 = iun(g, O_ZEXT(), T_I64(), icmp(g, C_GE(), T_I64(), c, num(g, 65536)))
        let size = iop(g, O_ADD(), T_I64(), num(g, 2), iop(g, O_ADD(), T_I64(), b3, b4))
        // All four bytes in one number, the first one lowest
        let x0 = iop(g, O_OR(), T_I64(), iop(g, O_AND(), T_I64(), c, num(g, 63)), num(g, 128))
        let x1 = iop(g, O_OR(), T_I64(), iop(g, O_AND(), T_I64(), iop(g, O_SHR(), T_I64(), c, num(g, 6)), num(g, 63)), num(g, 128))
        let x2 = iop(g, O_OR(), T_I64(), iop(g, O_AND(), T_I64(), iop(g, O_SHR(), T_I64(), c, num(g, 12)), num(g, 63)), num(g, 128))
        let two = char_bytes(g, iop(g, O_OR(), T_I64(), iop(g, O_SHR(), T_I64(), c, num(g, 6)), num(g, 192)), x0)
        let three = char_bytes(g, iop(g, O_OR(), T_I64(), iop(g, O_SHR(), T_I64(), c, num(g, 12)), num(g, 224)), char_bytes(g, x1, x0))
        let four = char_bytes(g, iop(g, O_OR(), T_I64(), iop(g, O_SHR(), T_I64(), c, num(g, 18)), num(g, 240)), char_bytes(g, x2, char_bytes(g, x1, x0)))
        let all = choose(g, icmp(g, C_GE(), T_I64(), c, num(g, 65536)), four, choose(g, icmp(g, C_GE(), T_I64(), c, num(g, 2048)), three, two))
        let s = slot_new(g, 8, 8)
        put_store(g, s, 0 - 1, 0, M_I64(), all)
        let at = text_room(f, g, q, size, n)
        if g.dead == 0 { emit(g.m, O_MCOPY(), T_NONE(), at, s, real(g, size), 0, 0) }
        edge_to(g, done, no_val())
    }
    join_close(g, done)
}
fn char_bytes(mut g: Low, first: int, rest: int) -> int { return iop(g, O_OR(), T_I64(), first, iop(g, O_SHL(), T_I64(), rest, num(g, 8))) }

// a + b of texts: a new text
fn join_text(mut f: Front, mut g: Low, n: int, x: int, tx: int, y: int, ty: int) -> int {
    if g.dead == 1 { return val2(g, 0 - 1, 0 - 1) }
    let a = if lay_parts(g, row(f, g, tx)) > 2 { freeze(f, g, x, tx, TY_STR()) } else { x }
    let b = if lay_parts(g, row(f, g, ty)) > 2 { freeze(f, g, y, ty, TY_STR()) } else { y }
    let i = real(g, part(g, a, 1))
    let len = iop(g, O_ADD(), T_I64(), i, part(g, b, 1))
    let t = mem_temp(f, g, TY_STR(), n)
    mem_use(g, a, n)
    mem_use(g, b, n)
    let to = mem_alloc(f, g, mem_new_region(g, t, 0, n), len)
    emit(g.m, O_MCOPY(), T_NONE(), to, real(g, part(g, a, 0)), i, 0, 0)
    emit(g.m, O_MCOPY(), T_NONE(), real(g, iop(g, O_ADD(), T_I64(), to, i)), real(g, part(g, b, 0)), real(g, part(g, b, 1)), 0, 0)
    let r = val2(g, to, len)
    hold_set(g, r, t, 0, 0)
    return r
}
