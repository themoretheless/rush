// Soa<T>: every number of T stands in a column of its own, one behind the other in one block. The column behind numbers with together B
// bytes begins at address + capacity * B, so the columns of a structure inside of T are the columns of a Soa of that structure.
// An element has no address: it is a place of kind PW_COL, whose parts are loaded and stored each in its column.

// The bytes of the first n scalars of row r, each in the size it has in memory
fn col_bytes(g: Low, r: int, n: int) -> int {
    mut sum = 0
    for i in irange(0, n) { sum += fmt_size(g.l.sf.d[g.l.r.at.d[r] + i] & 15) }
    return sum
}

// Address of the column of part i of place p
fn col_base(mut g: Low, p: int, i: int) -> int {
    let at = g.s.pl.a.d[p]
    let before = g.s.pl.c.d[p] + col_bytes(g, g.s.pl.er.d[p], i)
    return iop(g, O_ADD(), T_I64(), g.vp.d[at], iop(g, O_MUL(), T_I64(), g.vp.d[at + 1], num(g, before)))
}
fn col_form(g: Low, p: int, i: int) -> int {
    let k = g.l.sf.d[place_scalar(g, p, i)]
    return k + g.s.pl.fl.d[p] + (ctz64(fmt_size(k & 15)) << 4)
}
fn col_load(mut g: Low, p: int, i: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    return put_load(g, g.l.st.d[place_scalar(g, p, i)], col_base(g, p, i), g.vp.d[g.s.pl.a.d[p] + 2], 0, col_form(g, p, i))
}
fn col_store(mut g: Low, p: int, i: int, x: int) {
    if g.dead == 1 || x == 0 - 1 { return }
    put_store(g, col_base(g, p, i), g.vp.d[g.s.pl.a.d[p] + 2], 0, col_form(g, p, i) & 0 - 1 - MF_RO(), refit(g, x, g.l.st.d[place_scalar(g, p, i)]))
}

// Can values of type t stand in columns? Structures of numbers, bool, char and enums without parts, with at most 16 numbers
fn col_fits(mut f: Front, mut g: Low, t: int, n: int) -> bool {
    let r = row(f, g, t)
    if g.l.r.mem.d[r] == 0 && mem_bits(f, g, t) == 0 && !has_raw(f, g, t) { return true }
    let x = low_err(f, g, 335, n)
    say(f, "a `Soa` keeps structures of at most 16 numbers, bool and characters; this is ")
    tell_ty(f, t)
    why(f, x, f.ast.at.d[n])
    say(f, "lists, texts and arrays stand beside it, in a list of their own with the same index")
    g.dead = 1
    return false
}

fn prim_columns(mut f: Front, mut g: Low, n: int, b: int, c: int, rty: int) -> int {
    let t = ty_head(f.ty, tl_at(f.ty, cl_args(g, c), 0))
    if !col_fits(f, g, t, n) { return none_of(f, g, rty) }
    let r = row(f, g, t)
    if b == B_C_SIZE() { return val1(g, num(g, col_bytes(g, r, lay_parts(g, r)))) }
    let v = cl_get(g, c, 0)
    let at = val_new(g, 3)
    g.vp.d[at] = real(g, part(g, v, 0))
    g.vp.d[at + 1] = real(g, cl_int(g, c, 1))
    g.vp.d[at + 2] = real(g, cl_int(g, c, 2))
    lent_seen(g, v)
    let who = holder(g, v)
    let way = hold_way(g, v)
    let p = place_new(g, PW_COL(), at, 0 - 1, 0, way_flags(way), r, t)
    if who < 0 { place_hold(g, p, who, 0, way_keep(way)) }
    else if (way & MF_THRU()) != 0 { place_hold(g, p, who, hold_path(g, v), way) }
    else { place_hold(g, p, who, mt_elem(g.t, hold_path(g, v)), way & 0 - 1 - MF_LOOK()) }
    if b == B_C_AT() { return place_lend(g, p) }
    if b == B_C_LOAD() { return place_get(f, g, p, n) }
    place_set(f, g, p, cl_get(g, c, 3), t, n)
    return no_val()
}

// ps.x of a Soa<Particle> in a program, and not a field of the Soa itself, which only the library sees: there the element is a parameter
fn is_column(f: Front, n: int) -> bool {
    mut t = ty_head(f.ty, f.ast.ty.d[f.ast.a.d[n]])
    if f.ty.kind.d[t] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[t]) }
    return f.ty.kind.d[t] == K_NOM() && f.ty.kind.d[ty_head(f.ty, tl_at(f.ty, f.ty.b.d[t], 0))] == K_NOM()
}

// Column i of the Soa at `of`: a run, or the Soa of a structure inside
fn col_place(mut f: Front, mut g: Low, of: int, i: int, n: int) -> int {
    let t = ty_head(f.ty, tl_at(f.ty, f.ty.b.d[g.s.pl.ty.d[of]], 0))
    let to = ty_of(f, g, n)
    if !col_fits(f, g, t, n) { return place_val(g, none_of(f, g, to), row(f, g, to), to) }
    let r = row(f, g, t)
    let v = place_read(g, of)
    let before = col_bytes(g, r, g.l.f.part.d[g.l.r.fs.d[r] + i])
    let base = iop(g, O_ADD(), T_I64(), part(g, v, 0), iop(g, O_MUL(), T_I64(), part(g, v, 2), num(g, before)))
    let whole = of_lang(f, to, LANG_SOA())
    let w = val_new(g, if whole { 3 } else { 2 })
    g.vp.d[w] = base
    g.vp.d[w + 1] = part(g, v, 1)
    if whole { g.vp.d[w + 2] = part(g, v, 2) }
    if holder(g, v) >= 0 {
        // The path has the step to the elements first, ps[*].x, so different columns are different places and an element is above all of them
        let path = mt_field(g.t, mt_elem(g.t, mt_field(g.t, hold_path(g, v), 0)), i)
        hold_set(g, w, holder(g, v), path, if whole { hold_way(g, v) } else { bor(hold_way(g, v), MF_LOOK()) })
    }
    return place_val(g, w, row(f, g, to), to)
}
