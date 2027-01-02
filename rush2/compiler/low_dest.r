// Where values go: destinations, making the variants of an enum, conversions that the checker asked for.
//
// `ex` gives the value of an expression, `go` sends it to a destination. What has several ways to its end (if, match, blocks, expanded
// calls) hands the destination down to each of them, so that `match f(x) { .. }` over an expanded f needs no tag: `return Some(y)` goes
// straight to the arm.

struct Dests { k: Ints, a: Ints, b: Ints, c: Ints, lev: Ints }          // lev: regions that are open there

fn DK_NONE() -> int { return 0 }        // number 0: nobody wants the value
fn DK_JOIN() -> int { return 1 }        // a = join, b = variable of the trace that holds the value there or -1
fn DK_COND() -> int { return 2 }        // a, b = joins for true and false
fn DK_SPLIT() -> int { return 3 }       // a = split (low_match.r)
fn DK_CONV() -> int { return 4 }        // a = node, b = activation that requested the conversion, then c
fn DK_EXIT() -> int { return 5 }        // the variables behind the first a of g.s.ends end, and the accumulators from number b - 1 on when b > 0; then c
fn DK_RET() -> int { return 6 }         // result of the function that is made

fn dests_new() -> Dests { return Dests { k: ints_new(64), a: ints_new(64), b: ints_new(64), c: ints_new(64), lev: ints_new(64) } }

fn dests_begin(mut g: Low) {
    g.s.ds.k.n = 0 ; g.s.ds.a.n = 0 ; g.s.ds.b.n = 0 ; g.s.ds.c.n = 0 ; g.s.ds.lev.n = 0
    dest_new(g, DK_NONE(), 0, 0, 0)
}

fn dest_new(mut g: Low, k: int, a: int, b: int, c: int) -> int {
    ints_push(g.s.ds.a, a)
    ints_push(g.s.ds.b, b)
    ints_push(g.s.ds.c, c)
    ints_push(g.s.ds.lev, scope_level(g))
    return ints_push(g.s.ds.k, k)
}

// A join for values of type ty and the destination that leads to it
fn dest_join(mut f: Front, mut g: Low, ty: int, node: int) -> int {
    let t = mem_temp(f, g, ty, node)
    let far = ty_kind(f, ty) == K_PTR()
    let j = join_open(g, row(f, g, ty))
    return dest_new(g, DK_JOIN(), j, t, if far { 2 } else { b2i(is_alias(f, ty)) })
}
// Closes it: the value that arrived
fn dest_close(mut g: Low, d: int) -> int {
    let v = join_close(g, g.s.ds.a.d[d])
    let t = g.s.ds.b.d[d]
    if t < 0 || g.dead == 1 { return v }
    if g.s.ds.c.d[d] == 2 {
        // An address: it matters only when it came from a place that is known
        let r = lent_find(g, t, 0)
        if r != t { hold_set(g, v, r & 4294967295, r >> 32, g.s.me.lent.got) } else if g.s.me.lent.got == MF_THRU() { hold_set(g, v, t, 0, MF_THRU()) }
        return v
    }
    hold_set(g, v, t, 0, 0)
    if g.s.ds.c.d[d] == 1 { lent_seen(g, v) }
    return v
}

// The destination of node n when its value goes to d: the conversions of n stand in between
fn dest_conv(f: Front, mut g: Low, n: int, d: int) -> int {
    if f.ast.cv.d[n] == 0 || d == 0 { return d }
    return dest_new(g, DK_CONV(), n, g.s.act, d)
}

// Does the value go to a condition or a match without anything in between?
fn dest_kind(g: Low, d: int) -> int {
    mut x = d
    while g.s.ds.k.d[x] == DK_EXIT() { x = g.s.ds.c.d[x] }
    return g.s.ds.k.d[x]
}

// Value v of type ty arrives at d. Control goes on behind this only when nobody wanted the value
fn leave(mut f: Front, mut g: Low, d: int, v: int, ty: int, n: int) {
    if d == 0 || g.dead == 1 { return }
    let k = g.s.ds.k.d[d]
    let a = g.s.ds.a.d[d]
    if k == DK_JOIN() {
        let w = mem_get(f, g, g.s.ds.b.d[d], 0, v, ty, n)
        scopes_free(g, g.s.ds.lev.d[d])
        edge_to(g, a, w)
        return
    }
    if k == DK_COND() {
        let c = part(g, v, 0)
        scopes_free(g, g.s.ds.lev.d[d])
        edge_pair(g, c, a, g.s.ds.b.d[d])
        return
    }
    if k == DK_SPLIT() { split_value(f, g, a, v, ty, n, g.s.ds.lev.d[d]) ; return }
    if k == DK_CONV() {
        // An expanded call can return straight to the caller's
        // conversion. Substitute the caller's type arguments there:
        // the callee may know nothing about its result's target rank.
        let owner = g.s.ds.b.d[d]
        let old = g.s.act
        if old != owner { act_enter(g, owner) }
        conv_go(f, g, a, 0, v, ty, g.s.ds.c.d[d])
        if old != owner { act_enter(g, old) }
        return
    }
    if k == DK_EXIT() {
        let w = if g.s.ends.n > a { mem_out(f, g, v, ty, n) } else { v }
        if g.s.ds.b.d[d] > 0 { acc_leave(f, g, g.s.ds.b.d[d] - 1, n) }
        ends_run(f, g, a, n)
        // Exits further out must not end the same variables again; other ways out of the block still have to
        let all = g.s.ends.n
        if all > a { g.s.ends.n = a }
        leave(f, g, g.s.ds.c.d[d], w, ty, n)
        g.s.ends.n = all
        return
    }
    fn_return(f, g, v, ty, n)
}

// Variant i of the enum type ty with the content vf (a value of the row lay_variant) arrives at d
fn leave_variant(mut f: Front, mut g: Low, d: int, ty: int, i: int, vf: int, n: int) {
    if d == 0 || g.dead == 1 { return }
    let k = g.s.ds.k.d[d]
    if k == DK_SPLIT() { split_known(f, g, g.s.ds.a.d[d], i, vf, n, g.s.ds.lev.d[d]) ; return }
    if k == DK_EXIT() {
        mut c = vf
        if g.s.ds.b.d[d] > 0 { acc_leave(f, g, g.s.ds.b.d[d] - 1, n) }
        if g.s.ends.n > g.s.ds.a.d[d] {
            if vf != no_val() { c = content_of(g, mem_out(f, g, variant_value(f, g, ty, i, vf), ty, n), row(f, g, ty), i) }
            ends_run(f, g, g.s.ds.a.d[d], n)
        }
        let all = g.s.ends.n
        if all > g.s.ds.a.d[d] { g.s.ends.n = g.s.ds.a.d[d] }
        leave_variant(f, g, g.s.ds.c.d[d], ty, i, c, n)
        g.s.ends.n = all
        return
    }
    leave(f, g, d, variant_value(f, g, ty, i, vf), ty, n)
}

// ---- variants -----------------------------------------------------------------------------------------------------------
// The enum value that is variant i with content vf
fn variant_value(mut f: Front, mut g: Low, ty: int, i: int, vf: int) -> int {
    let r = row(f, g, ty)
    let kind = g.l.r.kind.d[r]
    if g.dead == 1 { return val_new(g, lay_parts(g, r)) }
    if kind == LK_MENUM() { return vf }
    let v = val_new(g, lay_parts(g, r))
    let vr = g.l.r.fs.d[r] + i
    let m = g.l.v.n.d[vr]
    if kind == LK_NICHE() {
        if m == 0 && nichefull(g, r) != i {
            part_set(g, v, g.l.r.ns.d[r], kst(g, g.l.st.d[g.l.r.at.d[r] + g.l.r.ns.d[r]], g.l.v.tag.d[vr]))
        }
        else { val_put(g, v, 0, vf, m) }
    } else {
        part_set(g, v, 0, num(g, g.l.v.tag.d[vr]))
        if kind == LK_ENUM() { if m > 0 { val_put(g, v, 1, vf, m) } }
        else {
            for x in irange(0, m) {
                let to = g.l.vmap.d[g.l.v.map.d[vr] + x]
                part_set(g, v, to, refit(g, part(g, vf, x), g.l.st.d[g.l.r.at.d[r] + to]))
            }
        }
    }
    if vf != no_val() { hold_as(g, v, vf) }
    return v
}

// The variant with content of an enum without a tag
fn nichefull(g: Low, r: int) -> int {
    for i in irange(0, g.l.r.nf.d[r]) { if g.l.v.n.d[g.l.r.fs.d[r] + i] > 0 { return i } }
    return 0 - 1
}

// ---- putting structures together ---------------------------------------------------------------------------------------------
// A structure or the content of a variant (row r) that belongs to a new value of type ty: a place whose fields are filled one by one
fn make_new(mut f: Front, mut g: Low, r: int, ty: int, n: int) -> int {
    let x = mem_temp(f, g, ty, n)
    mut p = 0
    if g.l.r.mem.d[r] == 1 { p = place_at(g, mem_block(f, g, x, 0, g.l.r.size.d[r], g.l.r.align.d[r], n), 0 - 1, 0, 0, r, ty) }
    else {
        let m = lay_parts(g, r)
        p = place_new(g, PW_VAL(), if m == 0 { no_val() } else { val_new(g, m) }, 0 - 1, 0, 0, r, ty)
    }
    place_hold(g, p, x, 0, 0)
    return p
}

// The same for variant i of the enum type ty
fn make_variant(mut f: Front, mut g: Low, ty: int, i: int, n: int) -> int {
    let r = row(f, g, ty)
    let vr = lay_variant(g.l, r, i)
    let p = make_new(f, g, vr, ty, n)
    // The enum can contain a borrowed address in another variant. In
    // this constructor only the fields of i exist. For example, the Err
    // arm of a Result<record.Rec, Error> carries no pointer to the tape.
    // The absence of a bare address in such a value is known.
    let x = g.s.pl.who.d[p]
    if raw_var(g, x) == 1 {
        mut plain = true
        for j in irange(0, g.l.r.nf.d[vr]) {
            if lent_kind(f, g, g.l.f.ty.d[g.l.r.fs.d[vr] + j]) != 1 { plain = false }
        }
        if plain { raw_mark(g, x, 2) }
    }
    if g.l.r.kind.d[r] == LK_MENUM() { put_store(g, g.s.pl.a.d[p], 0 - 1, 0, g.l.r.ns.d[r], num(g, g.l.v.tag.d[g.l.r.fs.d[r] + i])) }
    return p
}

fn make_field(mut f: Front, mut g: Low, p: int, i: int, v: int, ty: int, n: int) {
    if g.dead == 1 { return }
    let r = g.s.pl.row.d[p]
    let fld = g.l.r.fs.d[r] + i
    if g.l.f.box.d[fld] == 0 {
        place_set(f, g, part_place(f, g, p, i), v, ty, n)
        return
    }
    let seal = lay_seal(f, g.s.pl.ty.d[p])
    if seal != 0 { seal_field(f, g, p, seal, v, ty, n) ; return }
    // Behind an address: a block of its own
    let who = g.s.pl.who.d[p]
    let path = mt_field(g.t, g.s.pl.path.d[p], field_step(g, r, i))
    let fr = row(f, g, ty)
    let b = mem_block(f, g, who, path, g.l.r.size.d[fr], g.l.r.align.d[fr], n)
    let q = place_at(g, b, 0 - 1, 0, 0, fr, ty)
    place_hold(g, q, who, mt_elem(g.t, path), 0)
    place_set(f, g, q, v, ty, n)
    if g.s.pl.k.d[p] == PW_MEM() { put_store(g, g.s.pl.a.d[p], g.s.pl.b.d[p], g.s.pl.c.d[p] + g.l.f.off.d[fld], M_I64() + g.s.pl.fl.d[p], b) }
    else { g.vp.d[g.s.pl.a.d[p] + g.l.f.part.d[fld]] = b }
}

// The finished value
fn make_val(mut g: Low, p: int) -> int {
    let r = g.s.pl.row.d[p]
    if lay_parts(g, r) == 0 { return no_val() }
    let v = if g.l.r.mem.d[r] == 1 { val1(g, g.s.pl.a.d[p]) } else { g.s.pl.a.d[p] }
    hold_set(g, v, g.s.pl.who.d[p], g.s.pl.path.d[p], 0)
    if is_ptr(g, g.s.pl.ty.d[p]) && g.s.pl.who.d[p] >= 0 { raw_read(g, v) }
    return v
}
// v, an address, was read from a variable: it leads to the place it was taken from
fn raw_read(mut g: Low, v: int) {
    if v == no_val() || g.dead == 1 { return }
    let who = holder(g, v)
    if who < 0 { return }
    let r = lent_find(g, who, hold_path(g, v))
    if r != who + (hold_path(g, v) << 32) { hold_set(g, v, r & 4294967295, r >> 32, g.s.me.lent.got) ; return }
    let x = lent_base(g, who, hold_path(g, v)) & 4294967295
    if raw_var(g, x) == 3 || g.s.me.lent.got == MF_THRU() { hold_set(g, v, who, hold_path(g, v), MF_THRU()) ; return }
    // No origin: memory that was just made, or a constant
    if raw_var(g, x) == 2 { hold_set(g, v, 0 - 1, 0, 0) }
}

// v becomes the content of place q, which had none; copies as the trace answers
fn place_set(mut f: Front, mut g: Low, q: int, v: int, ty: int, n: int) {
    if g.dead == 1 || v == no_val() { return }
    if g.s.pl.k.d[q] != PW_MEM() || !place_mem(g, q) {
        place_put(g, q, mem_get(f, g, g.s.pl.who.d[q], g.s.pl.path.d[q], v, ty, n))
        return
    }
    let who = holder(g, v)
    lent_note(g, g.s.pl.who.d[q], g.s.pl.path.d[q], v, lent_kind(f, g, ty))
    let to = place_addr(g, q)
    let bits = mem_bits(f, g, ty)
    mut gone = 0
    if bits == 0 { mem_use(g, v, n) }
    else if who >= 0 && g.s.pl.who.d[q] >= 0 {
        mem_at(g)
        let s = mt_get(g.t, g.s.pl.who.d[q], g.s.pl.path.d[q], who, hold_path(g, v), bits + (way_mt(hold_way(g, v)) & 0 - 1 - MF_ADDR()) + own_mark(f, g, ty, g.s.pl.who.d[q]), n)
        if g.t.pass == 2 {
            let how = if g.s.me.safe != 0 { MH_DEEP() } else { how_moved(f, g, s, v, ty) }
            if how == MH_BITS() { if mt_clear(g.t, s) { gone = src_of(g, v) } }
            else {
                copy_call(f, g, ty, how, to, part(g, v, 0), region_place(g, mt_region(g.t, s), q))
                return
            }
        }
    }
    bytes_copy(g, to, part(g, v, 0), row_of_size(f, g, ty))
    src_clear(f, g, gone)
}

// A variant with one field or none, made of a value
fn variant_of(mut f: Front, mut g: Low, ty: int, i: int, v: int, vty: int, n: int) -> int {
    let r = row(f, g, ty)
    let p = make_variant(f, g, ty, i, n)
    if g.l.v.nf.d[g.l.r.fs.d[r] + i] > 0 { make_field(f, g, p, 0, v, vty, n) }
    return make_val(g, p)
}

fn OPT_NONE() -> int { return 0 }       // variants of the option and the result of the library
fn OPT_SOME() -> int { return 1 }
fn RES_OK() -> int { return 0 }
fn RES_ERR() -> int { return 1 }

// ---- conversions -------------------------------------------------------------------------------------------------------------------
// The type after conversion i of node n, which is applied to a value of type ty; 0 when it does not matter: a number that loses nothing
// goes straight to the next one
fn conv_type(mut f: Front, mut g: Low, n: int, i: int, ty: int) -> int {
    let cv = f.ast.cv.d[n]
    mut t = cty(f, g, cv >> 32)
    if ((cv >> (8 * i)) & 255) == CV_SHAPE() && (f.ty.flags.d[t] & TF_PAR()) != 0 {
        ice(f, g, "a tensor conversion still has a symbolic shape after substitution", n)
        return ty
    }
    mut j = 3
    while j > i {
        let c = (cv >> (8 * j)) & 255
        if c != 0 {
            if c != CV_SOME() && c != CV_OK() { return if ((cv >> (8 * i)) & 255) == CV_FREEZE() { frozen_type(f, ty) } else { 0 } }
            t = ty_head(f.ty, ty_arg(f, t, 0))
        }
        j -= 1
    }
    return t
}

// What a container is seen as
fn frozen_type(mut f: Front, ty: int) -> int {
    if of_lang(f, ty, LANG_STRING()) { return TY_STR() }
    return ty_run(f.ty, run_elem(f, ty))
}

// Value v of node n after all its conversions
fn conv_all(mut f: Front, mut g: Low, n: int, v0: int) -> int {
    if f.ast.cv.d[n] == 0 { return v0 }
    return conv_rest(f, g, n, 0, v0, ty_made(f, g, n))
}

// Value v0 of type t0 after the conversions of node n from number from on
fn conv_rest(mut f: Front, mut g: Low, n: int, from: int, v0: int, t0: int) -> int {
    let cv = f.ast.cv.d[n]
    mut v = v0
    mut ty = t0
    for i in irange(from, 4) {
        let c = (cv >> (8 * i)) & 255
        if c != 0 && g.dead == 0 {
            let to = conv_type(f, g, n, i, ty)
            if g.s.ext.sizes.n > 0 { dim_conversion(f, g, n, c, v, ty, 0) }
            if to != 0 && to != ty {
                v = conv_step(f, g, n, c, v, ty, to)
                ty = to
            }
        }
    }
    return v
}

// The conversions of node n from number i on, applied to a value of type ty on its way to d
fn conv_go(mut f: Front, mut g: Low, n: int, i: int, v: int, ty: int, d: int) {
    if g.dead == 1 { return }
    let c = if i > 3 { 0 } else { (f.ast.cv.d[n] >> (8 * i)) & 255 }
    if c == 0 { leave(f, g, d, v, ty, n) ; return }
    let to = conv_type(f, g, n, i, ty)
    if g.s.ext.sizes.n > 0 { dim_conversion(f, g, n, c, v, ty, d) }
    if to == 0 || to == ty { conv_go(f, g, n, i + 1, v, ty, d) ; return }
    let last = i == 3 || ((f.ast.cv.d[n] >> (8 * (i + 1))) & 255) == 0
    if last && (c == CV_SOME() || c == CV_OK()) {
        let k = if c == CV_SOME() { OPT_SOME() } else { RES_OK() }
        leave_variant(f, g, d, to, k, variant_of(f, g, to, k, v, ty, n), n)
        return
    }
    conv_go(f, g, n, i + 1, conv_step(f, g, n, c, v, ty, to), to, d)
}

// Two distinct named axes can both become "_" in this instance. The
// equality is still owed, including before wrapping a tensor in Some or Ok.
fn dim_conversion(mut f: Front, mut g: Low, n: int, c: int, v: int, ty: int, dest: int) {
    if c != CV_SHAPE() && c != CV_SOME() && c != CV_OK() { return }
    let raw = want_inner(f, f.ast.cv.d[n] >> 32)
    if f.ty.kind.d[ty] != K_NOM() || !is_nom(f, raw, f.ty.a.d[ty]) { return }
    // A direct return has the same obligation as a fall-through result.
    // Point to the named result even when a call was expanded into it.
    if dest > 0 && g.s.act >= 0 && g.s.ac.clo.d[g.s.act] == 0 {
        let d = g.s.ac.d.d[g.s.act]
        let ret = g.s.ac.ret.d[g.s.act]
        mut out = dest
        while out != ret && g.s.ds.k.d[out] == DK_EXIT() { out = g.s.ds.c.d[out] }
        if out == ret && f.de.kind.d[d] == D_FN() && raw == info(f, d, I_RESULT()) {
            dim_results(f, g, d, v, ty)
            return
        }
    }
    dim_binding(f, g, raw, v, ty, n)
}

fn conv_step(mut f: Front, mut g: Low, n: int, c: int, v: int, ty: int, to: int) -> int {
    if g.dead == 1 { return val_new(g, lay_parts(g, row(f, g, to))) }
    if c <= CV_FWIDEN() || c == CV_LITERAL() { return val1(g, num_conv(f, g, n, ty, to, part(g, v, 0))) }
    if c == CV_SOME() { return variant_value(f, g, to, OPT_SOME(), variant_of(f, g, to, OPT_SOME(), v, ty, n)) }
    if c == CV_OK() { return variant_value(f, g, to, RES_OK(), variant_of(f, g, to, RES_OK(), v, ty, n)) }
    if c == CV_FREEZE() || c == CV_GROW() {
        let e = elem_of(f, ty)
        if e != 0 && shape_conversion(f, e, elem_of(f, to)) != 0 {
            dim_elems(f, g, place_val(g, v, row(f, g, ty), ty), elem_of(f, to), n, 0)
        }
        if c == CV_FREEZE() { return freeze(f, g, v, ty, to) }
        return grow(f, g, v, ty, to, n)
    }
    if c == CV_ITER() { return conv_iter(f, g, v, ty, to, n) }
    if c == CV_ERROR() { return conv_error(f, g, v, ty, to, n) }
    if c == CV_JSON() { return conv_json(f, g, v, ty, to, n) }
    if c == CV_DYN() { return conv_dyn(f, g, v, ty, to, n) }
    if c == CV_CALLER() { return conv_caller(f, g, v, ty, to) }
    if c == CV_EXACT() { return conv_exact(f, g, v, ty, to, n) }
    if c == CV_ROWS() { return conv_rows(f, g, v, ty, to, n) }
    if c == CV_TEXT() { return char_text(f, g, v, n) }
    if c == CV_TENSOR() { return conv_tensor(f, g, v, ty, to, n) }
    if c == CV_ITEMS() { return conv_items(f, g, v, ty) }
    if c == CV_SHAPE() {
        if of_lang(f, ty, LANG_TENSOR()) { return conv_shape(f, g, v, ty, to, n) }
        dim_narrow(f, g, place_val(g, v, row(f, g, ty), ty), to, n, 0)
    }
    return v
}

// A list, text or array seen as a run: its address and length
fn freeze(mut f: Front, mut g: Low, v: int, ty: int, to: int) -> int {
    let k = f.ty.kind.d[ty]
    let who = holder(g, v)
    let way = hold_way(g, v)
    if k == K_ARR() {
        let r = val2(g, part(g, v, 0), num(g, f.ty.a.d[ty_head(f.ty, f.ty.b.d[ty])]))
        hold_set(g, r, who, hold_path(g, v), bor(way & 0 - 1 - MF_ADDR(), MF_LOOK()))
        return r
    }
    if k == K_MUT() {
        // The address of a list or array, or a place of this function: a second name for it
        let r = run_seen(f, g, place_given(f, g, v, ty))
        return if f.ty.kind.d[to] == K_MRUN() { run_excl(g, r, g.m.pos) } else { r }
    }
    if lay_parts(g, row(f, g, ty)) <= 2 { return v }
    let r = val2(g, part(g, v, 0), part(g, v, 1))
    let opt = of_lang(f, ty, LANG_OPTION())
    let path = if who < 0 || opt { hold_path(g, v) } else { mt_field(g.t, hold_path(g, v), 0) }
    hold_set(g, r, who, path, bor(way, MF_LOOK()))
    return r
}

// w, a list of capacity 0, lies over the elements of v, a run or its address: a second name for the list that owns them, or for what a view
// sees. As a view it would be lost, because a list and what is made of lists has no views
fn hold_list(mut g: Low, w: int, v: int) {
    if holder(g, v) < 0 { return }
    let way = hold_way(g, v)
    mut p = hold_path(g, v)
    if (way & MF_LOOK()) == 0 { hold_set(g, w, holder(g, v), p, MF_THRU() + (way & MF_PART())) ; return }
    // The elements stand in part 0 of their list, see freeze
    if p > 0 { if g.t.pa.step.d[p] == 0 { p = g.t.pa.up.d[p] } }
    hold_set(g, w, holder(g, v), p, way & MF_PART())
}

// A run with exactly as many elements as an array has
fn conv_exact(mut f: Front, mut g: Low, v: int, ty: int, to: int, n: int) -> int {
    let s = freeze(f, g, v, ty, 0)
    let count = f.ty.a.d[ty_head(f.ty, f.ty.b.d[to])]
    must(g, icmp(g, C_EQ(), T_I64(), part(g, s, 1), num(g, count)), site_at(f, g, K_SLICE(), n))
    let r = val1(g, part(g, s, 0))
    hold_set(g, r, holder(g, s), hold_path(g, s), bor(hold_way(g, s) & 0 - 1 - MF_LOOK(), MF_ADDR()))
    return r
}

// Rows that are lists or arrays, seen as runs: a new run of these views
fn conv_rows(mut f: Front, mut g: Low, v: int, ty: int, to: int, n: int) -> int {
    let s = freeze(f, g, v, ty, 0)
    let e = run_elem(f, to)
    let len = real(g, part(g, s, 1))
    let x = mem_block_var(g, n)
    let base = if is_kst(g, len) { mem_block(f, g, x, 0, cval(g, len) * 16, 8, n) } else { mem_array(f, g, mem_new_region(g, x, 0, n), len, 16) }
    let path = mt_elem(g.t, 0)
    let c = count_open(g, num(g, 0), len, g.w.n)
    if g.dead == 0 {
        let seen = run_seen(f, g, run_place(f, g, s, run_elem(f, ty), count_at(g, c)))
        place_put(g, place_elem(g, base, count_at(g, c), row(f, g, e), e, 0), mem_own(f, g, x, path, seen, e, n))
    }
    count_close(g, c)
    let r = val2(g, base, len)
    hold_set(g, r, x, 0, MF_LOOK())
    return r
}

// The run a list is while nobody changes it, as a value of its own
fn grow(mut f: Front, mut g: Low, v: int, ty: int, to: int, n: int) -> int {
    let r = val_new(g, 3)
    let len = if ty == TY_STR() || f.ty.kind.d[ty] != K_ARR() { part(g, v, 1) } else { num(g, f.ty.a.d[ty_head(f.ty, f.ty.b.d[ty])]) }
    part_set(g, r, 1, len)
    let c = real(g, len)
    if is_kst(g, c) { if cval(g, c) == 0 { return list_empty(g) } }
    if ty == TY_STR() && holder(g, v) < 0 {
        // A constant: capacity 0 tells that it is not our memory
        part_set(g, r, 0, part(g, v, 0))
        part_set(g, r, 2, num(g, 0))
        return r
    }
    let e = if ty == TY_STR() { TY_U8() } else { ty_head(f.ty, f.ty.a.d[ty]) }
    let x = mem_temp(f, g, to, n)
    let er = row(f, g, e)
    let size = g.l.r.size.d[er]
    let reg = mem_new_region(g, x, 0, n)
    mut p = 0
    if mem_bits(f, g, e) == 0 {
        mem_use(g, v, n)
        p = copy_bytes(f, g, reg, part(g, v, 0), iop(g, O_MUL(), T_I64(), len, num(g, size)))
    } else {
        // The elements go over: moved out of a new array, copied otherwise
        let s = mem_elems(f, g, x, v, ty, e, n)
        let how = if g.t.pass == 1 { MH_BITS() } else if g.s.me.safe != 0 { MH_DEEP() } else { mt_how(g.t, s) }
        if s < 0 || how == MH_BITS() { p = copy_bytes(f, g, reg, part(g, v, 0), iop(g, O_MUL(), T_I64(), len, num(g, size))) }
        else { p = copy_run(f, g, e, how, reg, part(g, v, 0), len, n) }
    }
    part_set(g, r, 0, p)
    part_set(g, r, 2, len)
    hold_set(g, r, x, 0, 0)
    return r
}

// The region of new memory for a place of the trace
fn mem_new_region(mut g: Low, x: int, path: int, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if x < 0 { return region_task(g) }
    mem_at(g)
    let s = mt_new(g.t, x, path, n)
    if g.t.pass == 1 { return region_task(g) }
    return region_part(g, mt_region(g.t, s))
}

// The same for a list of `bytes` bytes, known here, whose elements own nothing. In the region of the present scope a slot of the frame will do, as for
// arrays (mem_block): 0 - 2 - its address. Such a list has capacity 0, like a constant: the memory is nobody's, and when it grows it moves to the region
fn LIST_SLOT_MOST() -> int { return 4096 }
fn mem_list_room(mut g: Low, x: int, bytes: int, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if x < 0 { return region_task(g) }
    mem_at(g)
    let s = mt_new(g.t, x, 0, n)
    if g.t.pass == 1 { return region_task(g) }
    let r = mt_region(g.t, s)
    if g.s.me.safe == 0 && g.s.me.over < 0 && r >= 0 && r == g.t.here && bytes > 0 && bytes <= LIST_SLOT_MOST() && g.s.me.frame + bytes <= 4 * LIST_SLOT_MOST() {
        g.s.me.frame += lay_up(bytes, 16)
        return 0 - 2 - slot_new(g, max2(bytes, 8), 16)
    }
    return region_part(g, r)
}

// The elements of the run or array v become those of the new list x: decision point, -1 = nothing to decide
fn mem_elems(mut f: Front, mut g: Low, x: int, v: int, ty: int, e: int, n: int) -> int {
    if holder(g, v) < 0 || g.dead == 1 { return 0 - 1 }
    mem_at(g)
    let to = mt_elem(g.t, mt_field(g.t, 0, 0))
    let way = way_mt(hold_way(g, v))
    let view = f.ty.kind.d[ty] != K_ARR() && (way & MF_LOOK()) == 0
    let flags = mem_bits(f, g, e) + (way & (MF_EACH() + MF_OUT())) + (if view || (way & MF_THRU()) != 0 { MF_THRU() } else { 0 })
    return mt_get(g.t, x, to, holder(g, v), mt_elem(g.t, hold_path(g, v)), flags, n)
}

// A list or text without elements
fn list_empty(mut g: Low) -> int {
    let r = val_new(g, 3)
    part_set(g, r, 0, num(g, 16))
    part_set(g, r, 1, num(g, 0))
    part_set(g, r, 2, num(g, 0))
    return r
}
