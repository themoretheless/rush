// Loops over the fields of a type and the variants of an enum, questions about types (docs/consts.md 3, check_meta.r).
//
// The body of such a loop is walked once for each field, with the type of the field in the place of f.Type. Its variable is a thing:
// CT_META with a = type, b = variant or -1, c = field or -1.

fn CT_META() -> int { return 6 }
fn MQ_FIELDS() -> int { return 100 }    // numbers of RK_BUILTIN from check_meta.r
fn MQ_NAME() -> int { return 102 }
fn MQ_INDEX() -> int { return 103 }
fn MQ_DOC() -> int { return 104 }
fn MQ_HAS_DEFAULT() -> int { return 105 }
fn MQ_GET() -> int { return 107 }
fn MQ_AT() -> int { return 108 }
fn MQ_DEFAULT() -> int { return 109 }
fn MQ_IS() -> int { return 110 }
fn MQ_PARTIAL() -> int { return 111 }
fn MQ_IS_STRUCT() -> int { return 113 }
fn MQ_IS_ENUM() -> int { return 114 }
fn MQ_IS_NUMBER() -> int { return 115 }
fn MQ_ATTR() -> int { return 117 }
fn MQ_TYPE_ATTR() -> int { return 118 }
fn MQ_SET() -> int { return 119 }
fn MQ_HAS() -> int { return 120 }
fn MQ_PART() -> int { return 121 }
fn MQ_BUILD() -> int { return 122 }
fn MQ_FIELDS_LEN() -> int { return 123 }
fn MQ_VARIANTS_LEN() -> int { return 124 }
fn MQ_TYPE_DOC() -> int { return 125 }
fn MQ_QUALIFIED_NAME() -> int { return 127 }
fn MQ_BROKEN() -> int { return 126 }

// v.fields: those of one variant; -1 = s lists something else
fn meta_variant(mut f: Front, mut g: Low, s: int) -> int { return if f.ast.k.d[s] == N_FIELD() { ints_at(g.th.b, meta_thing(f, g, f.ast.a.d[s])) } else { 0 - 1 } }
fn meta_many(mut g: Low, r: int, v: int, one: bool) -> int {
    let what = if v >= 0 { lay_variant(g.l, r, v) } else { r }
    let kind = g.l.r.kind.d[what]
    return if one && v < 0 && kind != LK_STRUCT() { 0 } else if kind == LK_PLAIN() { 0 } else { g.l.r.nf.d[what] }
}
fn meta_rounds(mut f: Front, mut g: Low, ty: int, v: int, one: bool) -> int {
    let count = meta_many(g, row(f, g, ty), v, one)
    mut rounds = 0
    for q in irange(0, count) { if !one || meta_seen(f, g, ty, v, q) { rounds += 1 } }
    return rounds
}
fn go_meta(mut f: Front, mut g: Low, n: int) {
    let s = f.ast.b.d[n]
    let one = rnum(f.ast.rf.d[n]) == MQ_FIELDS()
    let ty = cty(f, g, tl_at(f.ty, f.ast.xt.d[n], 0))
    let r = row(f, g, ty)
    let v = if one { meta_variant(f, g, s) } else { 0 - 1 }
    let what = if v >= 0 { lay_variant(g.l, r, v) } else { r }
    let count = meta_many(g, r, v, one)
    let x = round_new(g, n, join_open(g, 0), 0)
    let a = g.s.act
    let pars = g.s.pars
    let args = g.s.args
    let local = rnum(f.ast.rf.d[f.ast.a.d[n]])
    let par = f.ty.a.d[f.lo.ty.d[local]]
    let level = g.s.ends.n
    // Rounds are the fields that this code may see
    round_sums(f, g, x, num(g, meta_rounds(f, g, ty, v, one)), 0)
    mut at = 0
    for i in irange(0, count) {
        let seen = !one || meta_seen(f, g, ty, v, i)
        if g.dead == 0 && seen {
            let old = round_begin(f, g, x, num(g, at))
            if one {
                g.s.ac.pars.d[a] = tl_push(f, pars, par)
                g.s.ac.args.d[a] = tl_push(f, args, g.l.f.ty.d[g.l.r.fs.d[what] + i])
                act_enter(g, a)
            }
            let t = thing_new(g, CT_META(), ty, if one { v } else { i }, if one { i } else { 0 - 1 })
            let r1 = var_row(f, g, local)
            g.s.vr.ty.d[r1] = f.lo.ty.d[local]
            g.s.vr.pl.d[r1] = place_val(g, val1(g, t), row(f, g, f.lo.ty.d[local]), f.lo.ty.d[local])
            go(f, g, f.ast.c.d[n], 0)
            g.s.ends.n = level
            round_end(f, g, x, old)
        }
        if seen { at += 1 }
    }
    g.s.ac.pars.d[a] = pars
    g.s.ac.args.d[a] = args
    act_enter(g, a)
    round_total(f, g, x)
    edge_to(g, g.s.lp.out.d[x], no_val())
    join_close(g, g.s.lp.out.d[x])
}

// May the code that asks know this field? Without `pub` only code of the same package, and the library in types that are not its own
fn meta_seen(mut f: Front, mut g: Low, ty: int, v: int, i: int) -> bool {
    if v >= 0 || f.ty.kind.d[ty] != K_NOM() { return true }
    let here = pkg_of(f, g.s.ac.d.d[g.s.act])
    if here == 1 || here == pkg_of(f, f.ty.a.d[ty]) { return true }
    let rec = meta_record(f, ty, v, i)
    return f.ast.d.d[f.de.pool.d[rec + FI_NODE()]] == 1
}

// The list with one type more
fn tl_push(mut f: Front, list: int, ty: int) -> int {
    let base = f.ix.stk.n
    if list != 0 { for i in irange(0, tl_len(f.ty, list)) { ints_push(f.ix.stk, tl_at(f.ty, list, i)) } }
    ints_push(f.ix.stk, ty)
    return stk_list(f, base)
}

// The row of the thing that the variable x of such a loop is
fn meta_thing(mut f: Front, mut g: Low, x: int) -> int {
    let p = part(g, place_read(g, var_place(f, g, rnum(f.ast.rf.d[x]), x)), 0)
    if g.dead == 1 { return 0 }
    if !is_thing(p) { ice(f, g, "a field that is not known", x) ; return 0 }
    return thing_row(p)
}

// f.get(x), f.at(mut x): the place of the field in x
fn meta_place(mut f: Front, mut g: Low, n: int) -> int {
    let t = meta_thing(f, g, f.ast.a.d[callee(f, n)])
    let q = meta_arg(f, g, n)
    if g.dead == 1 { return place_val(g, none_of(f, g, ty_made(f, g, n)), row(f, g, ty_made(f, g, n)), ty_made(f, g, n)) }
    let whole = if g.th.b.d[t] >= 0 { place_variant(g, q, g.th.b.d[t]) } else { q }
    return part_place(f, g, whole, g.th.c.d[t])
}
fn meta_arg(mut f: Front, mut g: Low, n: int) -> int {
    let x = f.ast.a.d[list_at(f.ast, f.ast.b.d[n], 0)]
    return pl_through(f, g, pl(f, g, if f.ast.k.d[x] == N_MUT() { f.ast.a.d[x] } else { x }))
}

// The type that node x names
fn named_type(mut f: Front, mut g: Low, x: int) -> int {
    let ty = ty_of(f, g, x)
    return if f.ty.kind.d[ty] == K_META() { ty_head(f.ty, f.ty.a.d[ty]) } else { ty }
}

// T.name: a function that is a type has its name
fn put_title(mut o: Bytes, mut f: Front, ty: int) {
    if f.ty.kind.d[ty] == K_ITEM() { put_name(o, f.nm, f.de.name.d[f.ty.a.d[ty]]) } else { put_type(o, f, ty) }
}

// f(..a): the function that the type me is, called with the fields of the structure in the second argument of n
fn apply_call(mut f: Front, mut g: Low, n: int, d: int, me: int) -> int {
    if f.ty.kind.d[me] != K_ITEM() { ice(f, g, "arguments for a function without a name", n) ; g.dead = 1 ; return no_val() }
    let x = f.ast.a.d[list_at(f.ast, f.ast.b.d[n], 1)]
    let from = pl_through(f, g, pl(f, g, x))
    if g.dead == 1 { return no_val() }
    let c = cl_open(f, g, f.ty.a.d[me], f.ty.b.d[me], n)
    for i in irange(0, cl_np(g, c)) {
        let q = part_place(f, g, from, i)
        cl_val(f, g, c, i, place_get(f, g, q, x), g.s.pl.ty.d[q], x)
    }
    return cl_go(f, g, c, d)
}

// The value of a question
fn ex_meta(mut f: Front, mut g: Low, n: int) -> int {
    let q = rnum(f.ast.rf.d[n])
    if q == B_TYPE_NAME() || q == MQ_QUALIFIED_NAME() {
        mut o = bytes_new(32)
        let ty = named_type(f, g, f.ast.a.d[n])
        if q == B_TYPE_NAME() { put_title(o, f, ty) } else { put_type_in(o, f, ty, 0, true) }
        return text_const(g, o, 0, o.n)
    }
    if q == MQ_TYPE_DOC() {
        let of = named_type(f, g, f.ast.a.d[n])
        let kind = f.ty.kind.d[of]
        if kind != K_ITEM() && kind != K_NOM() { return text_const(g, f.src.text, 0, 0) }
        let node = f.de.node.d[f.ty.a.d[of]]
        return doc_line(f, g, dec(f.ast, node, R_DOC()), dec(f.ast, node, R_DOC() + 1))
    }
    if q >= MQ_ATTR() { return ex_meta_more(f, g, n, q) }
    if q >= MQ_IS_STRUCT() {
        let ty = named_type(f, g, f.ast.a.d[n])
        let k = f.ty.kind.d[ty]
        if q == MQ_IS_NUMBER() { return val1(g, truth(g, is_int_ty(ty) || is_float_ty(ty))) }
        if q == MQ_IS_ENUM() { return val1(g, truth(g, is_enum_ty(f, ty))) }
        if q == MQ_IS_STRUCT() { return val1(g, truth(g, k == K_TUPLE() || k == K_NOM() && !is_enum_ty(f, ty))) }
        later(f, g, "a question about a type", n)
        return no_val()
    }
    if q == MQ_GET() || q == MQ_AT() { return place_get(f, g, meta_place(f, g, n), n) }
    let call = f.ast.k.d[n] == N_CALL()
    let t = meta_thing(f, g, if call { f.ast.a.d[callee(f, n)] } else { f.ast.a.d[n] })
    if g.dead == 1 { return none_of(f, g, ty_of(f, g, n)) }
    let ty = g.th.a.d[t]
    let v = g.th.b.d[t]
    let i = g.th.c.d[t]
    if q == MQ_INDEX() { return val1(g, num(g, if i >= 0 { i } else { v })) }
    if q == MQ_IS() { return val1(g, is_variant(g, meta_arg(f, g, n), v)) }
    if q == MQ_PARTIAL() { return partial_new(f, g, ty_of(f, g, n), v, n) }
    let rec = meta_record(f, ty, v, i)
    if q == MQ_HAS_DEFAULT() { return val1(g, truth(g, rec != 0 && f.de.pool.d[rec + FI_DEFAULT()] != 0)) }
    if q == MQ_DEFAULT() { return ex_of(f, g, f.ty.a.d[ty], f.ty.b.d[ty], f.de.pool.d[rec + FI_DEFAULT()]) }
    if q == MQ_NAME() { return meta_name(f, g, rec, if i >= 0 { i } else { v }) }
    if q == MQ_DOC() { return meta_doc(f, g, meta_node(f, rec, i)) }
    later(f, g, "a question about a field", n)
    return none_of(f, g, ty_of(f, g, n))
}

// The record of a field or variant in f.de.pool, 0 = a tuple has none. Both kinds begin with the name
fn meta_record(mut f: Front, ty: int, v: int, i: int) -> int {
    if f.ty.kind.d[ty] != K_NOM() { return 0 }
    let d = f.ty.a.d[ty]
    sig(f, d)
    if v < 0 { return field_rec(f, d, i) }
    let r = variant_rec(f, d, v)
    if i < 0 { return r }
    return f.de.pool.d[r + VI_FIELDS()] + i * FI_SIZE()
}

// Parts without a name are called by their number
fn meta_name(mut f: Front, mut g: Low, rec: int, i: int) -> int {
    mut o = bytes_new(32)
    let name = if rec == 0 { 0 } else { f.de.pool.d[rec + FI_NAME()] }
    if name == 0 { put_int(o, i) } else { put_name(o, f.nm, name) }
    return text_const(g, o, 0, o.n)
}

// The node of a field or variant with this record, 0 = none
fn meta_node(f: Front, rec: int, i: int) -> int {
    if rec == 0 { return 0 }
    return f.de.pool.d[rec + if i >= 0 { FI_NODE() } else { VI_NODE() }]
}

// The first line of the documentation
fn meta_doc(mut f: Front, mut g: Low, x: int) -> int {
    let r = if x == 0 { 0 } else { f.ast.xt.d[x] }
    if r == 0 { return text_const(g, f.src.text, 0, 0) }
    return doc_line(f, g, f.ast.pool.d[r + M_DOC()], f.ast.pool.d[r + M_DOC() + 1])
}
// The first line of the documentation that stands at [from, to) of the sources
fn doc_line(mut f: Front, mut g: Low, from: int, to: int) -> int {
    mut a = from
    while a < to && f.src.text.d[a] == 47 { a += 1 }
    while a < to && f.src.text.d[a] == 32 { a += 1 }
    mut b = a
    while b < to && f.src.text.d[b] != 10 && f.src.text.d[b] != 13 { b += 1 }
    while b > a && f.src.text.d[b - 1] == 32 { b -= 1 }
    return text_const(g, f.src.text, a, b - a)
}

fn ex_meta_more(mut f: Front, mut g: Low, n: int, q: int) -> int {
    if q == MQ_ATTR() || q == MQ_TYPE_ATTR() { return meta_attribute(f, g, n, q == MQ_TYPE_ATTR()) }
    if q == MQ_BROKEN() {
        let p1 = partial_of_call(f, g, n)
        if g.dead == 1 { return none_of(f, g, TY_STR()) }
        let whole = ty_head(f.ty, tl_at(f.ty, f.ty.b.d[g.s.pl.ty.d[p1]], 0))
        if f.ty.kind.d[whole] != K_NOM() { return text_const(g, f.src.text, 0, 0) }
        if is_enum_ty(f, whole) || !has_inv(f, f.ty.a.d[whole]) { return text_const(g, f.src.text, 0, 0) }
        // The value may break its invariants here: that is the question
        g.s.ext.say.busy += 1
        let made = partial_build(f, g, whole, 0 - 1, p1, n)
        g.s.ext.say.busy -= 1
        return struct_broken(f, g, temp_place(f, g, made, whole, n), whole, n)
    }
    if q >= MQ_FIELDS_LEN() {
        let of = cty(f, g, tl_at(f.ty, f.ast.xt.d[n], 0))
        let one = q == MQ_FIELDS_LEN()
        let v = if one { meta_variant(f, g, f.ast.a.d[callee(f, n)]) } else { 0 - 1 }
        return if g.dead == 1 { none_of(f, g, TY_INT()) } else { val1(g, num(g, meta_rounds(f, g, of, v, one))) }
    }
    let list = f.ast.b.d[n]
    if q == MQ_BUILD() && list_len(f.ast, list) == 0 {
        let p0 = partial_of_call(f, g, n)
        return if g.dead == 1 { none_of(f, g, ty_of(f, g, n)) } else { partial_build(f, g, ty_of(f, g, n), 0 - 1, p0, n) }
    }
    if q == MQ_BUILD() {
        let t = meta_thing(f, g, f.ast.a.d[callee(f, n)])
        if g.dead == 1 { return none_of(f, g, ty_of(f, g, n)) }
        return partial_build(f, g, g.th.a.d[t], g.th.b.d[t], meta_arg(f, g, n), n)
    }
    if q == MQ_PART() { return place_get(f, g, partial_place(f, g, n), n) }
    let t2 = meta_thing(f, g, f.ast.a.d[list_at(f.ast, list, 0)])
    // The value first: it may look at the parts that are there
    mut u = no_val()
    mut uty = 0
    if q == MQ_SET() {
        let x = f.ast.a.d[list_at(f.ast, list, 1)]
        uty = ty_after(f, g, x)
        u = mem_snap(f, g, ex(f, g, x), uty, x)
    }
    if g.dead == 1 { return none_of(f, g, ty_of(f, g, n)) }
    let p = partial_of_call(f, g, n)
    let slot = partial_slot(f, g, t2)
    let variant = g.th.b.d[t2]
    let bits = part_place(f, g, p, 1 + slot / 64)
    let mask = num(g, 1 << (slot & 63))
    if q == MQ_HAS() {
        let there = icmp(g, C_NE(), T_I64(), iop(g, O_AND(), T_I64(), part(g, place_read(g, bits), 0), mask), num(g, 0))
        if variant < 0 { return val1(g, there) }
        return val1(g, iop(g, O_AND(), T_I32(), there, icmp(g, C_EQ(), T_I64(), part(g, place_read(g, part_place(f, g, p, 0)), 0), num(g, variant))))
    }
    // A field of another variant than the one that is being filled is a mistake of the program
    if variant >= 0 { must(g, icmp(g, C_EQ(), T_I64(), part(g, place_read(g, part_place(f, g, p, 0)), 0), num(g, variant)), site_at(f, g, K_ASSERT(), n)) }
    if g.dead == 1 { return no_val() }
    let fld = partial_first(f, g, g.th.a.d[t2]) + slot
    if u != no_val() { assign_to(f, g, part_place(f, g, p, fld), u, uty, n) }
    if g.dead == 0 { assign_to(f, g, bits, val1(g, iop(g, O_OR(), T_I64(), part(g, place_read(g, bits), 0), mask)), TY_U64(), n) }
    return no_val()
}

// f.attr("name"), T.attr("name"): the text of @name("…") in front of it; without a text it is empty
fn meta_attribute(mut f: Front, mut g: Low, n: int, whole: bool) -> int {
    let oty = ty_of(f, g, n)
    let x = f.ast.a.d[list_at(f.ast, f.ast.b.d[n], 0)]
    mut list = 0
    if whole {
        let ty = named_type(f, g, f.ast.a.d[callee(f, n)])
        if f.ty.kind.d[ty] == K_NOM() { list = dec(f.ast, f.de.node.d[f.ty.a.d[ty]], R_ATTRS()) }
    } else {
        let t = meta_thing(f, g, f.ast.a.d[callee(f, n)])
        if g.dead == 1 { return none_of(f, g, oty) }
        let node = meta_node(f, meta_record(f, g.th.a.d[t], g.th.b.d[t], g.th.c.d[t]), g.th.c.d[t])
        if node != 0 { if f.ast.xt.d[node] != 0 { list = f.ast.pool.d[f.ast.xt.d[node] + M_ATTRS()] } }
    }
    let v = ex(f, g, x)
    if g.dead == 1 { return none_of(f, g, oty) }
    let known = text_known(g, v)
    if known < 0 {
        let e = low_err(f, g, 524, x)
        say(f, "the name of an attribute has to be known while compiling")
        why(f, e, f.ast.at.d[x])
        say_quoted(f, "write it as a text: attr(^name^)")
        g.dead = 1
        return none_of(f, g, oty)
    }
    mut o = bytes_new(32)
    put_name(o, g.m.names, known)
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        let nm = f.ast.a.d[a]
        if f.nm.size.d[nm] == o.n && name_of(f.nm, o.d, 0, o.n) == nm {
            let args = f.ast.b.d[a]
            mut u = 0
            if list_len(f.ast, args) > 0 { u = attr_text(f, g, f.ast.a.d[list_at(f.ast, args, 0)]) } else { u = text_const(g, o, 0, 0) }
            return variant_value(f, g, oty, OPT_SOME(), variant_of(f, g, oty, OPT_SOME(), u, TY_STR(), n))
        }
    }
    return variant_value(f, g, oty, OPT_NONE(), variant_of(f, g, oty, OPT_NONE(), no_val(), 0, n))
}
// Texts and names as they are, numbers and everything else as they are written
fn attr_text(mut f: Front, mut g: Low, x: int) -> int {
    if f.ast.k.d[x] == N_STR() {
        mut o = bytes_new(32)
        put_slice(o, f.src.lits.d, f.ast.a.d[x], f.ast.b.d[x])
        return text_const(g, o, 0, o.n)
    }
    return text_const(g, f.src.text, f.ast.at.d[x], f.ast.to.d[x] - f.ast.at.d[x])
}

// ---- Partial<T>: which variant (field 0), one bit for each part, the parts (push_partial in lay.r) -------------------------------------------
// The field behind the bits, where the parts begin
fn partial_first(mut f: Front, mut g: Low, ty: int) -> int { return 1 + partial_words(partial_count(f, g, ty, 0 - 1)) }
// The parts of ty, or those of its variants in front of `before`
fn partial_count(mut f: Front, mut g: Low, ty: int, before: int) -> int {
    let r = row(f, g, ty)
    let k = f.ty.kind.d[ty]
    if k != K_TUPLE() && k != K_NOM() { return 0 }
    if !is_enum_ty(f, ty) { return if g.l.r.kind.d[r] == LK_STRUCT() { g.l.r.nf.d[r] } else { 0 } }
    mut n = 0
    for v in irange(0, if before < 0 { g.l.r.nf.d[r] } else { before }) { n += g.l.v.nf.d[g.l.r.fs.d[r] + v] }
    return n
}
// The number of the part that belongs to the description t
fn partial_slot(mut f: Front, mut g: Low, t: int) -> int {
    let v = g.th.b.d[t]
    return g.th.c.d[t] + if v < 0 { 0 } else { partial_count(f, g, g.th.a.d[t], v) }
}

// Nothing is there yet. Memory that is 0 is an empty container, an empty text, nothing to give back
fn partial_new(mut f: Front, mut g: Low, pty: int, v: int, n: int) -> int {
    let r = row(f, g, pty)
    if g.dead == 1 { return none_of(f, g, pty) }
    let which = val1(g, num(g, v))
    if g.l.r.mem.d[r] == 0 {
        let u = zero_value(f, g, pty, n)
        part_set(g, u, g.l.f.part.d[g.l.r.fs.d[r]], part(g, which, 0))
        return u
    }
    let p = make_new(f, g, r, pty, n)
    emit(g.m, O_MFILL(), T_NONE(), g.s.pl.a.d[p], num(g, 0), num(g, g.l.r.size.d[r]), 0, 0)
    place_put(g, part_place(f, g, p, 0), which)
    return make_val(g, p)
}

// The receiver of p.set(…), p.has(…), p.part(…)
fn partial_of_call(mut f: Front, mut g: Low, n: int) -> int { return pl_through(f, g, pl(f, g, f.ast.a.d[callee(f, n)])) }
fn partial_place(mut f: Front, mut g: Low, n: int) -> int {
    let t = meta_thing(f, g, f.ast.a.d[list_at(f.ast, f.ast.b.d[n], 0)])
    let p = partial_of_call(f, g, n)
    if g.dead == 1 { return place_val(g, none_of(f, g, ty_made(f, g, n)), row(f, g, ty_made(f, g, n)), ty_made(f, g, n)) }
    return part_place(f, g, p, partial_first(f, g, g.th.a.d[t]) + partial_slot(f, g, t))
}

// The structure ty (v = -1) or variant v of the enum ty, made of the parts that p holds
fn partial_build(mut f: Front, mut g: Low, ty: int, v: int, p: int, n: int) -> int {
    if v < 0 {
        let r = row(f, g, ty)
        if g.l.r.kind.d[r] != LK_STRUCT() || is_enum_ty(f, ty) { return zero_value(f, g, ty, n) }
        let s = make_new(f, g, r, ty, n)
        let from = partial_first(f, g, ty)
        for j in irange(0, g.l.r.nf.d[r]) {
            if g.dead == 0 { make_field(f, g, s, j, place_get(f, g, part_place(f, g, p, from + j), n), g.l.f.ty.d[g.l.r.fs.d[r] + j], n) }
        }
        if g.dead == 1 { return none_of(f, g, ty) }
        // Whoever makes a value owes its invariant, a reader of JSON too
        let made = make_val(g, s)
        struct_test(f, g, place_val(g, made, r, ty), n, 3)
        return if g.dead == 1 { none_of(f, g, ty) } else { made }
    }
    let first = partial_first(f, g, ty) + partial_count(f, g, ty, v)
    let to = make_variant(f, g, ty, v, n)
    let vr = row_of_fs(f, g, ty) + v
    for i in irange(0, g.l.v.nf.d[vr]) {
        if g.dead == 0 { make_field(f, g, to, i, place_get(f, g, part_place(f, g, p, first + i), n), g.l.f.ty.d[g.l.v.fs.d[vr] + i], n) }
    }
    if g.dead == 1 { return none_of(f, g, ty) }
    return variant_value(f, g, ty, v, make_val(g, to))
}
