// Places: where a value stands. The parts of a variable (they change: g.cur), the parts of a value (they never change: g.vp), or memory.
//
// Every variable is a place; fields, elements and contents of variants are places again. A type that lives in memory has one part, the
// address of its block; `place_open` goes from there to the block. The parts of a variant inside an enum whose variants share parts are
// found through a map (l.vmap), and may have another type in a register there: an i32 field in an i64 part.

fn PW_CUR() -> int { return 1 }         // a = first index in g.cur
fn PW_VAL() -> int { return 2 }         // a = first index in g.vp, b = source of an inlined resource argument or -1
fn PW_MEM() -> int { return 3 }         // a = base, b = index or -1, c = offset, fl = scale, flags and tag as in O_LOAD
fn PW_COL() -> int { return 4 }         // an element of a Soa or a part of it, low_col.r: a = first of three parts in g.vp (address, capacity,
                                        // index), c = bytes of the columns in front of it, fl = flags and tag

struct PlaceRows {
    k: Ints, a: Ints, b: Ints, c: Ints, fl: Ints,
    m: Ints, er: Ints,                  // map of the parts (-1 = none) and the row that describes what it leads to
    row: Ints, ty: Ints,
    who: Ints, path: Ints, way: Ints    // as in front of a value (low.r)
}

// Marks of our own in `way`, above those of mt.r
fn WAY_RO() -> int { return 1048576 }   // nobody changes the memory behind it while the function runs
fn WAY_TAG() -> int { return 21 }       // shift: number of the `mut` parameter it was reached through + 1
fn way_mt(way: int) -> int { return way & 65535 }
fn way_keep(way: int) -> int { return way & 0 - 1048576 }
fn way_flags(way: int) -> int { return (if (way & WAY_RO()) != 0 { MF_RO() } else { 0 }) + (((way >> WAY_TAG()) & 255) << 16) }

fn places_new() -> PlaceRows {
    let n = 256
    return PlaceRows { k: ints_new(n), a: ints_new(n), b: ints_new(n), c: ints_new(n), fl: ints_new(n), m: ints_new(n), er: ints_new(n), row: ints_new(n), ty: ints_new(n),
                    who: ints_new(n), path: ints_new(n), way: ints_new(n) }
}

fn places_begin(mut g: Low) {
    g.s.pl.k.n = 0 ; g.s.pl.a.n = 0 ; g.s.pl.b.n = 0 ; g.s.pl.c.n = 0 ; g.s.pl.fl.n = 0 ; g.s.pl.m.n = 0 ; g.s.pl.er.n = 0 ; g.s.pl.row.n = 0 ; g.s.pl.ty.n = 0
    g.s.pl.who.n = 0 ; g.s.pl.path.n = 0 ; g.s.pl.way.n = 0
}

fn place_new(mut g: Low, k: int, a: int, b: int, c: int, fl: int, row: int, ty: int) -> int {
    ints_push(g.s.pl.a, a)
    ints_push(g.s.pl.b, b)
    ints_push(g.s.pl.c, c)
    ints_push(g.s.pl.fl, fl)
    ints_push(g.s.pl.m, 0 - 1)
    ints_push(g.s.pl.er, row)
    ints_push(g.s.pl.row, row)
    ints_push(g.s.pl.ty, ty)
    ints_push(g.s.pl.who, 0 - 1)
    ints_push(g.s.pl.path, 0)
    ints_push(g.s.pl.way, 0)
    return ints_push(g.s.pl.k, k)
}

fn place_twin(mut g: Low, p: int) -> int {
    let q = place_new(g, g.s.pl.k.d[p], g.s.pl.a.d[p], g.s.pl.b.d[p], g.s.pl.c.d[p], g.s.pl.fl.d[p], g.s.pl.row.d[p], g.s.pl.ty.d[p])
    g.s.pl.m.d[q] = g.s.pl.m.d[p]
    g.s.pl.er.d[q] = g.s.pl.er.d[p]
    place_hold(g, q, g.s.pl.who.d[p], g.s.pl.path.d[p], g.s.pl.way.d[p])
    return q
}

fn place_hold(mut g: Low, p: int, who: int, path: int, way: int) {
    g.s.pl.who.d[p] = who
    g.s.pl.path.d[p] = path
    g.s.pl.way.d[p] = way
}

fn place_cur(mut g: Low, at: int, row: int, ty: int) -> int { return place_new(g, PW_CUR(), at, 0 - 1, 0, 0, row, ty) }

// The parts of value v as a place that never changes
fn place_val(mut g: Low, v: int, row: int, ty: int) -> int {
    let p = place_new(g, PW_VAL(), v, 0 - 1, 0, 0, row, ty)
    if v != no_val() { place_hold(g, p, holder(g, v), hold_path(g, v), hold_way(g, v)) }
    return p
}

fn place_at(mut g: Low, base: int, index: int, off: int, fl: int, row: int, ty: int) -> int {
    let b = real(g, base)
    return place_new(g, PW_MEM(), b, real(g, index), off, fl, row, ty)
}

fn place_mem(g: Low, p: int) -> bool { return g.l.r.mem.d[g.s.pl.row.d[p]] == 1 }

// Place p can never change
fn place_fixed(g: Low, p: int) -> bool { return g.s.pl.k.d[p] == PW_VAL() && !place_mem(g, p) }

// ---- parts of a place --------------------------------------------------------------------------------------------------
// The description of part i in l.so, l.sf, l.st
fn place_scalar(g: Low, p: int, i: int) -> int {
    let m = g.s.pl.m.d[p]
    if m < 0 { return g.l.r.at.d[g.s.pl.row.d[p]] + i }
    return g.l.r.at.d[g.s.pl.er.d[p]] + g.l.vmap.d[m + i]
}
fn part_index(g: Low, p: int, i: int) -> int {
    let m = g.s.pl.m.d[p]
    if m < 0 { return g.s.pl.a.d[p] + i }
    return g.s.pl.a.d[p] + g.l.vmap.d[m + i]
}

fn part_rty(g: Low, p: int) -> int {
    if p >= 0 { return g.m.ins.ty[p] }
    if p < 0 - 1 && (p & 1) != 0 { return g.lz.ty.d[(0 - 3 - p) / 2] }
    return 0
}

// The same bits in a register of another type
fn refit(mut g: Low, p: int, rty: int) -> int {
    let have = part_rty(g, p)
    if have == 0 || have == rty || rty == 0 { return p }
    if have == T_I64() && rty == T_I32() { return iun(g, O_TRUNC(), T_I32(), p) }
    if have == T_I32() && rty == T_I64() { return iun(g, O_ZEXT(), T_I64(), p) }
    return p
}

fn place_part(mut g: Low, p: int, i: int) -> int {
    let k = g.s.pl.k.d[p]
    if k == PW_MEM() { return place_load(g, p, i) }
    if k == PW_COL() { return col_load(g, p, i) }
    let at = part_index(g, p, i)
    let x = if k == PW_CUR() { g.cur.d[at] } else { g.vp.d[at] }
    if g.s.pl.m.d[p] < 0 { return x }
    return refit(g, x, g.l.st.d[g.l.r.at.d[g.s.pl.row.d[p]] + i])
}

// Part i of a place in memory. The load is written when somebody needs it, at the place where control is now
fn place_load(mut g: Low, p: int, i: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if place_mem(g, p) { return place_addr(g, p) }
    let s = place_scalar(g, p, i)
    let rty = g.l.st.d[s]
    let off = g.s.pl.c.d[p] + g.l.so.d[s]
    let k = g.l.sf.d[s] + g.s.pl.fl.d[p] + (if g.l.sa.d[g.l.r.at.d[g.s.pl.row.d[p]] + i] != 0 { MF_ANY() } else { 0 })
    let after = late_place(g)
    let x = if after < 0 { put_load(g, rty, g.s.pl.a.d[p], g.s.pl.b.d[p], off, k) } else { load_later(g, after, rty, g.s.pl.a.d[p], g.s.pl.b.d[p], off, k) }
    if g.s.pl.m.d[p] < 0 { return x }
    return refit(g, x, g.l.st.d[g.l.r.at.d[g.s.pl.row.d[p]] + i])
}

fn place_store(mut g: Low, p: int, i: int, x: int) {
    if x == 0 - 1 || g.dead == 1 { return }
    let s = place_scalar(g, p, i)
    let off = g.s.pl.c.d[p] + g.l.so.d[s]
    put_store(g, g.s.pl.a.d[p], g.s.pl.b.d[p], off, g.l.sf.d[s] + (g.s.pl.fl.d[p] & 0 - 1 - MF_RO()), refit(g, x, g.l.st.d[s]))
}

// The value at a place: a snapshot, except for what lives in memory, whose part is the address of the place itself
fn place_read(mut g: Low, p: int) -> int {
    let row = g.s.pl.row.d[p]
    let n = lay_parts(g, row)
    if n == 0 { return no_val() }
    let v = val_new(g, n)
    if g.dead == 1 { return v }
    for i in irange(0, n) {
        let x = place_part(g, p, i)
        g.vp.d[v + i] = x
    }
    mut way = g.s.pl.way.d[p]
    if g.s.pl.k.d[p] == PW_MEM() && place_mem(g, p) { way = bor(way, MF_ADDR()) }
    hold_set(g, v, g.s.pl.who.d[p], g.s.pl.path.d[p], way)
    if g.s.pl.k.d[p] != PW_VAL() { src_set(g, v, p) }
    else if g.s.pl.b.d[p] > 0 { src_set(g, v, g.s.pl.b.d[p]) }
    lent_name(g, v, g.s.pl.ty.d[p])
    return v
}

// The parts of v go to the place; copies and what the trace has to know are done
fn place_put(mut g: Low, p: int, v: int) {
    if g.dead == 1 { return }
    let row = g.s.pl.row.d[p]
    let n = lay_parts(g, row)
    if g.s.pl.k.d[p] == PW_MEM() {
        if place_mem(g, p) {
            let to = place_addr(g, p)
            bytes_copy(g, to, g.vp.d[v], g.l.r.size.d[row])
            return
        }
        for i in irange(0, n) { place_store(g, p, i, g.vp.d[v + i]) }
        return
    }
    if g.s.pl.k.d[p] == PW_COL() {
        for i in irange(0, n) { col_store(g, p, i, g.vp.d[v + i]) }
        return
    }
    if g.s.pl.k.d[p] == PW_VAL() {
        // Only while a value is put together (make_new)
        for i in irange(0, n) { g.vp.d[part_index(g, p, i)] = if g.s.pl.m.d[p] < 0 { g.vp.d[v + i] } else { refit(g, g.vp.d[v + i], g.l.st.d[place_scalar(g, p, i)]) } }
        return
    }
    for i in irange(0, n) {
        let x = g.vp.d[v + i]
        if g.s.pl.m.d[p] < 0 { cur_set(g, g.s.pl.a.d[p] + i, x) } else { cur_set(g, part_index(g, p, i), refit(g, x, g.l.st.d[place_scalar(g, p, i)])) }
    }
}

fn bytes_copy(mut g: Low, to: int, from: int, size: int) {
    if g.dead == 1 || size == 0 { return }
    let x = real(g, to)
    let y = real(g, from)
    if x == y { return }
    emit(g.m, O_MCOPY(), T_NONE(), x, y, num(g, size), 0, 0)
}

// ---- inside a place ----------------------------------------------------------------------------------------------------------
// The block of a type that lives in memory
fn place_open(mut g: Low, p: int) -> int {
    if g.s.pl.k.d[p] == PW_MEM() || !place_mem(g, p) { return p }
    let x = place_part(g, p, 0)
    let q = place_at(g, x, 0 - 1, 0, way_flags(g.s.pl.way.d[p]), g.s.pl.row.d[p], g.s.pl.ty.d[p])
    place_hold(g, q, g.s.pl.who.d[p], g.s.pl.path.d[p], g.s.pl.way.d[p])
    return q
}

// The address of a place in memory
fn place_addr(mut g: Low, p: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if g.s.pl.k.d[p] != PW_MEM() { return real(g, place_part(g, p, 0)) }
    mut x = g.s.pl.a.d[p]
    if g.s.pl.b.d[p] >= 0 { x = iop(g, O_ADD(), T_I64(), x, iop(g, O_SHL(), T_I64(), g.s.pl.b.d[p], num(g, (g.s.pl.fl.d[p] >> 4) & 15))) }
    return iop(g, O_ADD(), T_I64(), x, num(g, g.s.pl.c.d[p]))
}

// The number of field i of a row in paths: fields of the variants of an enum are numbered through
fn field_step(g: Low, row: int, i: int) -> int { return i - g.l.r.ty.d[row] * b2i(g.l.r.ty.d[row] < 0) }

fn part_place(mut f: Front, mut g: Low, p0: int, i: int) -> int {
    let p = place_open(g, p0)
    let row = g.s.pl.row.d[p]
    let fld = g.l.r.fs.d[row] + i
    let fty = g.l.f.ty.d[fld]
    let q = place_twin(g, p)
    if g.s.pl.who.d[p] >= 0 && (g.s.pl.way.d[p] & MF_THRU()) == 0 {
        // A value in a block of its own is memory like a container: whoever shares the block sees what changes inside
        let inside = if g.l.r.mem.d[row] == 1 { mt_elem(g.t, g.s.pl.path.d[p]) } else { g.s.pl.path.d[p] }
        g.s.pl.path.d[q] = mt_field(g.t, inside, field_step(g, row, i))
    }
    let part = g.l.f.part.d[fld]
    g.s.pl.ty.d[q] = fty
    if g.l.f.box.d[fld] != 0 { return place_unbox(f, g, p, q, fld) }
    // Project the owner's place along with the snapshot. A move of a
    // field can clear that field only, even inside another inline call.
    if g.s.pl.k.d[p] == PW_VAL() && g.s.pl.b.d[p] > 0 {
        let source = part_place(f, g, g.s.pl.b.d[p], i)
        g.s.pl.b.d[q] = source
    }
    // A borrow covers the pointer field itself (fl), but need not cover
    // the memory behind it (way). A recorder, for example, can point to
    // the same live tape from several read-only rows. Containers with
    // owned storage keep the guarantees for that storage as well.
    if f.ty.kind.d[fty] == K_PTR() && way_keep(g.s.pl.way.d[q]) != 0 {
        let enclosing = g.s.pl.ty.d[p]
        if enclosing <= 0 || f.ty.kind.d[enclosing] != K_NOM() || lends_raw(f, g, enclosing) {
            g.s.pl.way.d[q] = way_mt(g.s.pl.way.d[q])
        }
    }
    let frow = g.l.row.d[fty]
    g.s.pl.row.d[q] = frow
    if g.s.pl.m.d[p] >= 0 {
        g.s.pl.m.d[q] = g.s.pl.m.d[p] + part
        return q
    }
    g.s.pl.er.d[q] = frow
    if g.s.pl.k.d[p] == PW_MEM() { g.s.pl.c.d[q] += g.l.f.off.d[fld] } else if g.s.pl.k.d[p] == PW_COL() { g.s.pl.c.d[q] += col_bytes(g, row, part) } else { g.s.pl.a.d[q] += part }
    return q
}

// A field that is stored behind an address: the place it leads to
fn place_unbox(mut f: Front, mut g: Low, p: int, q: int, fld: int) -> int {
    let part = g.l.f.part.d[fld]
    mut x = 0 - 1
    if g.s.pl.k.d[p] == PW_MEM() && g.s.pl.m.d[p] < 0 {
        let off = g.s.pl.c.d[p] + g.l.f.off.d[fld]
        if g.dead == 0 { x = put_load(g, T_I64(), g.s.pl.a.d[p], g.s.pl.b.d[p], off, M_I64() + g.s.pl.fl.d[p]) }
    } else { x = place_part(g, p, part) }
    // The entry address stays fixed. close() can change the handle it points to
    // even while the enclosing value is borrowed for reading.
    let way = g.s.pl.way.d[q] & (if g.l.f.box.d[fld] == SB_ENTRY() { 0 - 1 - WAY_RO() } else { 0 - 1 })
    let path = if g.s.pl.who.d[q] >= 0 && (way & MF_THRU()) == 0 { mt_elem(g.t, g.s.pl.path.d[q]) } else { g.s.pl.path.d[q] }
    let fty = g.l.f.ty.d[fld]
    let r = place_at(g, x, 0 - 1, if g.l.f.box.d[fld] == SB_SHARED() { SHARED_HEAD() } else { 0 }, way_flags(way), row(f, g, fty), fty)
    place_hold(g, r, g.s.pl.who.d[q], path, way)
    return r
}

// The content of variant v of the enum at p, when it is known that the enum is this variant
fn place_variant(mut g: Low, p0: int, v: int) -> int {
    let p = place_open(g, p0)
    let row = g.s.pl.row.d[p]
    let vrow = lay_variant(g.l, row, v)
    let kind = g.l.r.kind.d[row]
    let q = place_twin(g, p)
    if g.s.pl.k.d[p] == PW_VAL() && g.s.pl.b.d[p] > 0 {
        let source = place_variant(g, g.s.pl.b.d[p], v)
        g.s.pl.b.d[q] = source
    }
    g.s.pl.row.d[q] = vrow
    g.s.pl.ty.d[q] = 0
    if kind == LK_MENUM() || kind == LK_NICHE() && g.s.pl.m.d[p] < 0 { g.s.pl.er.d[q] = vrow ; return q }
    let vr = g.l.r.fs.d[row] + v
    let map = g.l.v.map.d[vr]
    if g.s.pl.m.d[p] < 0 {
        if kind == LK_ENUM() && g.s.pl.k.d[p] != PW_MEM() {
            g.s.pl.a.d[q] += 1
            g.s.pl.er.d[q] = vrow
        }
        else if kind == LK_ENUM() { g.s.pl.er.d[q] = vrow }
        else { g.s.pl.m.d[q] = map }
        return q
    }
    // A map behind a map
    let at = g.l.vmap.n
    for i in irange(0, g.l.r.n.d[vrow]) { ints_push(g.l.vmap, g.l.vmap.d[g.s.pl.m.d[p] + g.l.vmap.d[map + i]]) }
    g.s.pl.m.d[q] = at
    return q
}

// Element number `index` of the elements of type ety that begin at `base`; row = layout of ety
fn place_elem(mut g: Low, base: int, index: int, row: int, ety: int, way: int) -> int {
    let size = g.l.r.size.d[row]
    let fl = way_flags(way)
    if g.dead == 1 { return place_at(g, 0 - 1, 0 - 1, 0, fl, row, ety) }
    let i = real(g, index)
    if is_kst(g, i) && cval(g, i) >= 0 && cval(g, i) < 65536 { return place_at(g, base, 0 - 1, cval(g, i) * size, fl, row, ety) }
    if g.l.r.n.d[row] == 1 && g.l.r.mem.d[row] == 0 && (size == 1 || size == 2 || size == 4 || size == 8) {
        return place_at(g, base, i, 0, fl + (ctz64(size) << 4), row, ety)
    }
    let at = iop(g, O_ADD(), T_I64(), base, iop(g, O_MUL(), T_I64(), i, num(g, size)))
    return place_at(g, at, 0 - 1, 0, fl, row, ety)
}
