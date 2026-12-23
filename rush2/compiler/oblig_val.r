// Values of the walk over a body (oblig.r).
//
// A value stands for what a variable or expression holds at one moment; it never changes. The prover knows only numbers and
// runs of numbers. Everything else is taken apart here: a structure has parts, an enum has a tag and the parts of all its
// variants, a run of structures has one run for every field. Parts, lengths and terms are made when somebody asks for them,
// so a loop that changes a large structure costs nothing for the fields nobody looks at.
//
// Value 0 means "whatever": a part that no correct program reads (the content of None).

struct Vals {
    k: Ints, a: Ints, b: Ints, c: Ints, ty: Ints,
    t: Ints,                                // term of a number or of a run of numbers, 0 = not made yet
    ln: Ints,                               // term of the length
    sl: Ints,                               // start of its parts in pool; pool[sl - 1] = how many
    og: Ints,                               // unknown at the head of a loop: record in o.og
    fu: Ints,                               // run of runs: function of two indices
    ag: Ints,                               // how many loops were open or finished when it was made: its unknowns are that old
    sp: Ints,                               // place in slots, -1 = not interned
    pool: Ints,
    slots: i64_buf
}

// By type: shape, element or table of variants, number of parts and start of their types in pool
struct Shapes {
    k: Ints, el: Ints, n: Ints, at: Ints, pool: Ints,
    mt: Ints, ma: Ints, mp: Ints, mr: Ints, mslots: i64_buf,   // memory of substitutions: type, arguments, parameters, result
    pr: Ints,                                        // by type: is there an invariant within 1, 2, 3 levels? two bits each: 1 = no, 2 = yes
    has: Ints                                        // 3 * type + TB_*: 1 = it is nowhere inside, 2 = it is
}

fn SH_INT() -> int { return 1 }       // integers, bool, char, enums without fields, tags, lengths
fn SH_FLOAT() -> int { return 2 }
fn SH_PARTS() -> int { return 3 }     // structure, tuple, ()
fn SH_ENUM() -> int { return 4 }      // part 0 = tag, then the fields of all variants
fn SH_RUN() -> int { return 5 }       // run, array, list, text
fn SH_FN() -> int { return 6 }
fn SH_THING() -> int { return 7 }     // known only to be equal to itself

fn VK_TERM() -> int { return 1 }      // t
fn VK_FRESH() -> int { return 2 }     // unknown: a = name, b = 1: a total, whose type does not limit it yet
fn VK_MAKE() -> int { return 3 }      // parts; those that are missing are the parts of a
fn VK_PICK() -> int { return 4 }      // if formula a { b } else { c }
fn VK_AT() -> int { return 5 }        // element b (term) of run a
fn VK_STORE() -> int { return 6 }     // run a after element b (term) became c
fn VK_PUSH() -> int { return 7 }      // run a and one more element c
fn VK_PART() -> int { return 8 }      // run a from b (term) on, c (term) elements
fn VK_FILL() -> int { return 9 }      // run whose elements are all a
fn VK_LIST() -> int { return 10 }     // run of given elements: a = start in pool (count, elements)
fn VK_FN() -> int { return 11 }       // closure: a = node, b = activation that made it
fn VK_FNREF() -> int { return 12 }    // function by name: a = declaration, b = list of type arguments
fn VK_ALIAS() -> int { return 13 }    // second name of a place: a = record in o.pl
fn VK_FLOAT() -> int { return 14 }    // float constant: a = bits of the f64, or with b = 1 a whole number
fn VK_FOP() -> int { return 15 }      // operation a on the floats b and c
fn VK_PTR() -> int { return 16 }      // address of the elements of run a
fn VK_BODY() -> int { return 17 }     // body of a `for` as a closure: a = node, b = activation, c = record of its joins
fn VK_THING() -> int { return 18 }    // something of the program that has one term: a = type or declaration, b = what

fn vals_new() -> Vals {
    mut v = Vals { k: ints_new(4096), a: ints_new(4096), b: ints_new(4096), c: ints_new(4096), ty: ints_new(4096), t: ints_new(4096),
                   ln: ints_new(4096), sl: ints_new(4096), og: ints_new(4096), fu: ints_new(4096), ag: ints_new(4096), sp: ints_new(4096),
                   pool: ints_new(4096), slots: i64_buf(8192) }
    vals_reset(v)
    return v
}

fn vals_reset(mut v: Vals) {
    for i in irange(0, v.sp.n) { if v.sp.d[i] >= 0 { v.slots[v.sp.d[i]] = 0 } }
    v.k.n = 0 ; v.a.n = 0 ; v.b.n = 0 ; v.c.n = 0 ; v.ty.n = 0 ; v.t.n = 0 ; v.ln.n = 0 ; v.sl.n = 0 ; v.og.n = 0 ; v.fu.n = 0 ; v.ag.n = 0 ; v.sp.n = 0
    v.pool.n = 0
    ints_push(v.pool, 0)
    val_push(v, 0, 0, 0, 0, 0, 0)
}

fn shapes_new() -> Shapes {
    return Shapes { k: ints_new(1024), el: ints_new(1024), n: ints_new(1024), at: ints_new(1024), pool: ints_new(1024),
                    mt: ints_new(256), ma: ints_new(256), mp: ints_new(256), mr: ints_new(256), mslots: i64_buf(1024), pr: ints_new(1024), has: ints_new(1024) }
}

fn val_push(mut v: Vals, k: int, a: int, b: int, c: int, ty: int, age: int) -> int {
    ints_push(v.a, a)
    ints_push(v.b, b)
    ints_push(v.c, c)
    ints_push(v.ty, ty)
    ints_push(v.t, 0)
    ints_push(v.ln, 0)
    ints_push(v.sl, 0)
    ints_push(v.og, 0)
    ints_push(v.fu, 0)
    ints_push(v.ag, age)
    ints_push(v.sp, 0 - 1)
    return ints_push(v.k, k)
}

fn val_mix(h: int, x: int) -> int { return m31(h * 48271 + (x & 2147483647) + ((x >> 31) & 2147483647) * 3) }
fn val_hash(k: int, a: int, b: int, c: int, ty: int) -> int { return val_mix(val_mix(val_mix(val_mix(k + 1, a), b), c), ty) }

fn vals_grow(mut v: Vals) {
    let n = len(v.slots) * 2
    mut fresh = i64_buf(n)
    for i in irange(0, v.k.n) {
        if v.sp.d[i] >= 0 {
            mut p = val_hash(v.k.d[i], v.a.d[i], v.b.d[i], v.c.d[i], v.ty.d[i]) & (n - 1)
            while fresh[p] != 0 { p = (p + 1) & (n - 1) }
            fresh[p] = i
            v.sp.d[i] = p
        }
    }
    v.slots = fresh
}

// The value with this content; equal content gives the same value
fn ob_val(mut o: Ob, k: int, a: int, b: int, c: int, ty: int) -> int {
    if o.v.k.n * 2 >= len(o.v.slots) { vals_grow(o.v) }
    let mask = len(o.v.slots) - 1
    mut p = val_hash(k, a, b, c, ty) & mask
    while o.v.slots[p] != 0 {
        let i = o.v.slots[p]
        if o.v.k.d[i] == k && o.v.a.d[i] == a && o.v.b.d[i] == b && o.v.c.d[i] == c && o.v.ty.d[i] == ty { return i }
        p = (p + 1) & mask
    }
    let v = val_push(o.v, k, a, b, c, ty, ob_age(o))
    o.v.slots[p] = v
    o.v.sp.d[v] = p
    return v
}

// How many loops have begun before what is made now
fn ob_age(o: Ob) -> int { if o.x.fix != 0 { return 0 } ; return o.lp.l.n }

// A number or a run of numbers given by its term
fn ob_int(mut o: Ob, t: int, ty: int) -> int {
    let v = ob_val(o, VK_TERM(), t, 0, 0, ty)
    o.v.t.d[v] = t
    return v
}

fn ob_const(mut o: Ob, x: int, ty: int) -> int { return ob_int(o, t_int(o.p, x), ty) }

// Something unknown of this type. In the body of a quantifier it would have to depend on the name: the body is not understood then
fn ob_fresh(mut o: Ob, ty: int, name: int) -> int {
    if o.x.nq > 0 { o.x.bad = 1 }
    return val_push(o.v, VK_FRESH(), name, 0, 0, ty, ob_age(o))
}

// a == b, where one of them may be a choice between two constants: (if c { 1 } else { 0 }) == 1 is c
fn ob_eq(mut o: Ob, a: int, b: int) -> int {
    let x = if t_is_int(o.p, a) { b } else { a }
    let k = if t_is_int(o.p, a) { a } else { b }
    if o.p.t.k.d[x] == X_IF() && t_is_int(o.p, k) {
        let yes = o.p.t.b.d[x]
        let no = o.p.t.c.d[x]
        if t_is_int(o.p, yes) && t_is_int(o.p, no) {
            let c = o.p.t.a.d[x]
            if yes == k { if no == k { return f_true(o.p) } ; return c }
            if no == k { return f_not(o.p, c) }
            return f_false(o.p)
        }
    }
    return f_eq(o.p, a, b)
}

fn ob_unit(mut o: Ob) -> int { return ob_val(o, VK_MAKE(), 0, 0, 0, TY_UNIT()) }

// ---- types ----------------------------------------------------------------------------------------------
// The type of the length of an element, and of the tag of an enum: types of their own, because their ranges are known
fn ob_len_ty(mut f: Front) -> int { return ty_make(f.ty, K_META(), TY_INT(), 2) }
fn ob_tag_ty(mut f: Front, e: int) -> int { return ty_make(f.ty, K_META(), e, 1) }

fn ob_shape(mut f: Front, mut o: Ob, ty: int) -> int {
    while o.sh.k.n < f.ty.kind.n + 8 {
        ints_push(o.sh.k, 0)
        ints_push(o.sh.el, 0)
        ints_push(o.sh.n, 0)
        ints_push(o.sh.at, 0)
        ints_push(o.sh.pr, 0)
    }
    if o.sh.k.d[ty] != 0 { return o.sh.k.d[ty] }
    let s = ob_shape_of(f, o, ty)
    o.sh.k.d[ty] = s
    return s
}

fn ob_shape_of(mut f: Front, mut o: Ob, ty: int) -> int {
    let k = f.ty.kind.d[ty]
    let a = f.ty.a.d[ty]
    if k == K_FIXED() {
        if is_int_ty(ty) || ty == TY_BOOL() || ty == TY_CHAR() { return SH_INT() }
        if is_float_ty(ty) { return SH_FLOAT() }
        if ty == TY_UNIT() || ty == TY_NEVER() { return SH_PARTS() }
        if ty != TY_STR() { return SH_THING() }
        o.sh.el.d[ty] = TY_U8()
        return SH_RUN()
    }
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() {
        o.sh.el.d[ty] = ty_head(f.ty, a)
        return SH_RUN()
    }
    if k == K_TUPLE() {
        let at = o.sh.pool.n
        for i in irange(0, tl_len(f.ty, a)) { ints_push(o.sh.pool, ty_head(f.ty, tl_at(f.ty, a, i))) }
        o.sh.at.d[ty] = at
        o.sh.n.d[ty] = tl_len(f.ty, a)
        return SH_PARTS()
    }
    if k == K_FN() { return SH_FN() }
    if k == K_META() && f.ty.b.d[ty] != 0 { return SH_INT() }
    if k == K_NOM() { return ob_shape_nom(f, o, ty, a) }
    return SH_THING()
}

fn ob_shape_nom(mut f: Front, mut o: Ob, ty: int, d: int) -> int {
    if d == f.lang.d[LANG_STRING()] {
        o.sh.el.d[ty] = TY_U8()
        return SH_RUN()
    }
    if d == f.lang.d[LANG_LIST()] {
        o.sh.el.d[ty] = ty_head(f.ty, tl_at(f.ty, f.ty.b.d[ty], 0))
        return SH_RUN()
    }
    let known = sig(f, d)
    if !known || has_flag(f, d, DF_RESOURCE()) { return SH_THING() }
    let pars = info(f, d, I_GENS())
    let args = f.ty.b.d[ty]
    let first = info(f, d, I_FIELDS())
    let count = info(f, d, I_NFIELDS())
    mut w = ints_new(16)
    if f.de.kind.d[d] == D_STRUCT() {
        for i in irange(0, count) { ints_push(w, ty_subst(f.ty, f.de.pool.d[first + i * FI_SIZE() + FI_TYPE()], pars, args)) }
        ob_shape_parts(o, ty, w)
        return SH_PARTS()
    }
    if f.de.kind.d[d] != D_ENUM() { return SH_THING() }
    let table = ints_push(o.sh.pool, count)
    for v in irange(0, count) { ints_push(o.sh.pool, 0) }
    ints_push(w, ob_tag_ty(f, ty))
    for u in irange(0, count) {
        let vi = first + u * VI_SIZE()
        o.sh.pool.d[table + 1 + u] = w.n
        for j in irange(0, f.de.pool.d[vi + VI_NFIELDS()]) {
            ints_push(w, ty_subst(f.ty, f.de.pool.d[f.de.pool.d[vi + VI_FIELDS()] + j * FI_SIZE() + FI_TYPE()], pars, args))
        }
    }
    o.sh.el.d[ty] = table
    if w.n == 1 { return SH_INT() }
    ob_shape_parts(o, ty, w)
    return SH_ENUM()
}

fn ob_shape_parts(mut o: Ob, ty: int, w: Ints) {
    let at = o.sh.pool.n
    for i in irange(0, w.n) { ints_push(o.sh.pool, w.d[i]) }
    o.sh.at.d[ty] = at
    o.sh.n.d[ty] = w.n
}

// The first part that belongs to variant v of enum ty
fn ob_variant_at(mut f: Front, mut o: Ob, ty: int, v: int) -> int {
    ob_shape(f, o, ty)
    let table = o.sh.el.d[ty]
    if table == 0 || v >= o.sh.pool.d[table] { return 0 }
    return o.sh.pool.d[table + 1 + v]
}

// Number of variants of an enum, 0 for other types
fn ob_variants(mut f: Front, mut o: Ob, ty: int) -> int {
    if f.ty.kind.d[ty] != K_NOM() { return 0 }
    if f.de.kind.d[f.ty.a.d[ty]] != D_ENUM() { return 0 }
    ob_shape(f, o, ty)
    if o.sh.el.d[ty] == 0 { return 0 }
    return o.sh.pool.d[o.sh.el.d[ty]]
}

// A run of runs has the lengths of its elements as part 0; the parts of the elements follow
fn ob_nparts(mut f: Front, mut o: Ob, ty: int) -> int {
    if ob_shape(f, o, ty) != SH_RUN() { return o.sh.n.d[ty] }
    let e = o.sh.el.d[ty]
    let n = ob_nparts(f, o, e)
    if ob_shape(f, o, e) == SH_RUN() { return n + 1 }
    return n
}

fn ob_part_ty(mut f: Front, mut o: Ob, ty: int, k: int) -> int {
    if ob_shape(f, o, ty) != SH_RUN() { return o.sh.pool.d[o.sh.at.d[ty] + k] }
    let e = o.sh.el.d[ty]
    if ob_shape(f, o, e) != SH_RUN() { return ty_run(f.ty, ob_part_ty(f, o, e, k)) }
    if k == 0 { return ty_run(f.ty, ob_len_ty(f)) }
    return ty_run(f.ty, ob_part_ty(f, o, e, k - 1))
}

fn ob_elem(mut f: Front, mut o: Ob, ty: int) -> int {
    if ob_shape(f, o, ty) != SH_RUN() { return TY_ERR() }
    return o.sh.el.d[ty]
}

// A run whose elements are numbers, floats or things: one term in the prover
fn ob_is_leaf_run(mut f: Front, mut o: Ob, ty: int) -> bool {
    if ob_shape(f, o, ty) != SH_RUN() { return false }
    let s = ob_shape(f, o, o.sh.el.d[ty])
    return s == SH_INT() || s == SH_FLOAT() || s == SH_THING() || s == SH_FN()
}

// ---- ranges ------------------------------------------------------------------------------------------------
// No run has more elements: a size above 2^47 bytes ends the task when it is asked for (spec 2.1)
fn LEN_BITS() -> int { return 47 }

fn ob_lo(mut f: Front, mut o: Ob, ty: int) -> int {
    if is_signed_ty(ty) { return t_int(o.p, (0 - 1) << (int_bits(ty) - 1)) }
    return t_int(o.p, 0)
}

fn ob_hi(mut f: Front, mut o: Ob, ty: int) -> int {
    if ty == TY_INT() { return t_int(o.p, 9223372036854775807) }
    if ty == TY_U64() { return t_sub(o.p, t_pow2(o.p, 64), t_int(o.p, 1)) }
    if is_signed_ty(ty) { return t_int(o.p, (1 << (int_bits(ty) - 1)) - 1) }
    if is_int_ty(ty) { return t_int(o.p, (1 << int_bits(ty)) - 1) }
    if ty == TY_BOOL() { return t_int(o.p, 1) }
    if ty == TY_CHAR() { return t_int(o.p, 1114111) }
    if f.ty.kind.d[ty] == K_META() {
        if f.ty.b.d[ty] == 2 { return t_int(o.p, 1 << LEN_BITS()) }
        return t_int(o.p, max2(ob_variants(f, o, f.ty.a.d[ty]) - 1, 0))
    }
    return t_int(o.p, max2(ob_variants(f, o, ty) - 1, 0))
}

// ---- terms ---------------------------------------------------------------------------------------------------
// Numbers of 64 bits: a * 2^62 + b
fn ob_is_num(o: Ob, t: int) -> bool { return o.p.t.k.d[t] == X_INT() && o.p.t.a.d[t] >= 0 - 2 && o.p.t.a.d[t] <= 1 }
fn ob_num(o: Ob, t: int) -> int { return o.p.t.a.d[t] * (1 << 62) + o.p.t.b.d[t] }

// Is a - b the same number whatever the unknowns are? The number stands in o.x.diff then
fn ob_apart(mut o: Ob, a: int, b: int) -> bool {
    if a == b { o.x.diff = 0 ; return true }
    let d = t_sub(o.p, a, b)
    if !ob_is_num(o, d) { return false }
    o.x.diff = ob_num(o, d)
    return true
}

// The number, or for floats and things the identity, of a value
fn ob_term(mut f: Front, mut o: Ob, v: int) -> int {
    if v == 0 { return t_var(o.p, ob_name(o, 0, 0, 0), 0, 0) }
    if o.v.t.d[v] != 0 { return o.v.t.d[v] }
    let t = ob_term_of(f, o, v)
    o.v.t.d[v] = t
    return t
}

fn ob_term_of(mut f: Front, mut o: Ob, v: int) -> int {
    let k = o.v.k.d[v]
    let ty = o.v.ty.d[v]
    if ob_is_leaf_run(f, o, ty) { return ob_run(f, o, v) }
    if k == VK_AT() { return ob_read(f, o, o.v.a.d[v], o.v.b.d[v]) }
    if k == VK_PICK() {
        let x = ob_term(f, o, o.v.b.d[v])
        let y = ob_term(f, o, o.v.c.d[v])
        return ob_term_if(o, o.v.a.d[v], x, y)
    }
    if k == VK_FLOAT() { return t_app2(o.p, o.k.flit, t_int(o.p, o.v.a.d[v]), t_int(o.p, ty)) }
    if k == VK_FOP() {
        let x = ob_term(f, o, o.v.b.d[v])
        let y = if o.v.c.d[v] == 0 { t_int(o.p, 0) } else { ob_term(f, o, o.v.c.d[v]) }
        ob_args3(o, t_int(o.p, o.v.a.d[v] * 65536 + ty), x, y)
        return t_app(o.p, o.k.fop, o.ar)
    }
    mut lo = 0
    mut hi = 0
    if ob_shape(f, o, ty) == SH_INT() && (k != VK_FRESH() || o.v.b.d[v] == 0) {
        lo = ob_lo(f, o, ty)
        hi = ob_hi(f, o, ty)
    }
    if o.v.a.d[v] == 0 { o.v.a.d[v] = ob_name(o, 0, 0, 0) }
    let t = t_var(o.p, o.v.a.d[v], lo, hi)
    ob_new_unknown(o, v, 0, t)
    return t
}

fn ob_args3(mut o: Ob, x: int, y: int, z: int) {
    o.ar.n = 0
    ints_push(o.ar, x)
    ints_push(o.ar, y)
    ints_push(o.ar, z)
}

// if c { x } else { y }. When both differ by a constant the result is linear and nobody has to look at the two cases
fn ob_term_if(mut o: Ob, c: int, x: int, y: int) -> int {
    if x == y { return x }
    if ob_apart(o, x, y) { return t_add(o.p, y, t_mul(o.p, t_int(o.p, o.x.diff), t_truth(o.p, c))) }
    return t_if(o.p, c, x, y)
}

// Element i of the run r, a number
fn ob_read(mut f: Front, mut o: Ob, r: int, i: int) -> int {
    if r != 0 && o.v.k.d[r] == VK_AT() && o.v.t.d[r] == 0 {
        // an element of a run of runs: a function of both indices
        let up = o.v.a.d[r]
        if ob_is_leaf_run(f, o, o.v.ty.d[r]) { return t_app2(o.p, ob_grid(f, o, up), o.v.b.d[r], i) }
    }
    return t_at(o.p, ob_run(f, o, r), i)
}

// The function of two indices that gives the elements of a run of runs
fn ob_grid(mut f: Front, mut o: Ob, r: int) -> int {
    if o.v.fu.d[r] != 0 { return o.v.fu.d[r] }
    let e = ob_elem(f, o, ob_elem(f, o, o.v.ty.d[r]))
    mut lo = 0
    mut hi = 0
    if ob_shape(f, o, e) == SH_INT() {
        lo = ob_lo(f, o, e)
        hi = ob_hi(f, o, e)
    }
    let g = t_fun(o.p, 0, lo, hi)
    o.v.fu.d[r] = g
    ob_new_unknown(o, r, 3, g)
    return g
}

// The run of numbers v as a term
fn ob_run(mut f: Front, mut o: Ob, v: int) -> int {
    if v == 0 { return t_run(o.p, 0, 0, 0, t_var(o.p, 0, t_int(o.p, 0), 0)) }
    if o.v.t.d[v] != 0 { return o.v.t.d[v] }
    // Down the chain of writes, then up again: a long chain must not cost stack
    let base = o.wk.n
    mut x = v
    while o.v.t.d[x] == 0 && (o.v.k.d[x] == VK_STORE() || o.v.k.d[x] == VK_PUSH() || o.v.k.d[x] == VK_PART()) && o.v.a.d[x] != 0 {
        ints_push(o.wk, x)
        x = o.v.a.d[x]
    }
    if o.v.t.d[x] == 0 {
        let first = ob_run_of(f, o, x)
        o.v.t.d[x] = first
    }
    while o.wk.n > base {
        o.wk.n -= 1
        let y = o.wk.d[o.wk.n]
        let below = o.v.t.d[o.v.a.d[y]]
        let k = o.v.k.d[y]
        mut t = 0
        if k == VK_STORE() { t = t_store(o.p, below, o.v.b.d[y], ob_term(f, o, o.v.c.d[y])) }
        if k == VK_PUSH() { t = t_push(o.p, below, ob_term(f, o, o.v.c.d[y])) }
        if k == VK_PART() {
            if o.v.b.d[y] == t_int(o.p, 0) && o.v.c.d[y] == t_len(o.p, below) { t = below } else { t = t_part(o.p, below, o.v.b.d[y], o.v.c.d[y]) }
        }
        o.v.t.d[y] = t
    }
    return o.v.t.d[v]
}

fn ob_run_of(mut f: Front, mut o: Ob, v: int) -> int {
    let k = o.v.k.d[v]
    if k == VK_PICK() {
        let x = ob_run(f, o, o.v.b.d[v])
        let y = ob_run(f, o, o.v.c.d[v])
        return t_pick(o.p, o.v.a.d[v], x, y)
    }
    let e = ob_elem(f, o, o.v.ty.d[v])
    mut lo = 0
    mut hi = 0
    if ob_shape(f, o, e) == SH_INT() {
        lo = ob_lo(f, o, e)
        hi = ob_hi(f, o, e)
    }
    if k == VK_FILL() {
        let x = ob_term(f, o, o.v.a.d[v])
        if ob_is_num(o, x) { return t_run(o.p, 0, x, x, ob_len(f, o, v)) }
        let r = t_run(o.p, 0, lo, hi, ob_len(f, o, v))
        if o.x.nq == 0 {
            let i = t_idx(o.p, 0)
            ob_fact(o, f_all(o.p, i, t_int(o.p, 0), ob_len(f, o, v), ob_eq(o, t_at(o.p, r, i), x)))
        }
        ob_new_unknown(o, v, 1, r)
        return r
    }
    if k == VK_LIST() { return ob_list_run(f, o, v, lo, hi) }
    let t = t_run(o.p, o.v.a.d[v] * b2i(k == VK_FRESH()), lo, hi, ob_len(f, o, v))
    ob_new_unknown(o, v, 1, t)
    return t
}

// Few elements are written one after the other; of many only the smallest and greatest are known
fn ob_list_run(mut f: Front, mut o: Ob, v: int, lo0: int, hi0: int) -> int {
    let at = o.v.a.d[v]
    let n = o.v.pool.d[at]
    let ln = t_int(o.p, n)
    if n <= 16 {
        mut r = t_run(o.p, 0, lo0, hi0, ln)
        for i in irange(0, n) { r = t_store(o.p, r, t_int(o.p, i), ob_term(f, o, o.v.pool.d[at + 1 + i])) }
        return r
    }
    mut lo = lo0
    mut hi = hi0
    mut known = lo0 != 0
    mut least = 0
    mut most = 0
    for j in irange(0, n) {
        if known {
            let t = ob_term(f, o, o.v.pool.d[at + 1 + j])
            if ob_is_num(o, t) {
                let x = ob_num(o, t)
                if j == 0 || x < least { least = x ; lo = t }
                if j == 0 || x > most { most = x ; hi = t }
            } else {
                known = false
                lo = lo0
                hi = hi0
            }
        }
    }
    return t_run(o.p, 0, lo, hi, ln)
}

// ---- lengths ---------------------------------------------------------------------------------------------------
fn ob_len(mut f: Front, mut o: Ob, v: int) -> int {
    if v == 0 { return t_var(o.p, 0, t_int(o.p, 0), t_int(o.p, 1 << LEN_BITS())) }
    if o.v.ln.d[v] != 0 { return o.v.ln.d[v] }
    let t = ob_len_of(f, o, v)
    o.v.ln.d[v] = t
    return t
}

// The length that a type fixes, 0 = none
fn ob_len_by_type(mut f: Front, mut o: Ob, ty: int) -> int {
    if f.ty.kind.d[ty] != K_ARR() { return 0 }
    let n = ty_head(f.ty, f.ty.b.d[ty])
    if f.ty.kind.d[n] == K_NUM() { return t_int(o.p, f.ty.a.d[n]) }
    if f.ty.kind.d[n] == K_PAR() { return ob_par(f, o, n) }
    return 0
}

fn ob_len_of(mut f: Front, mut o: Ob, v: int) -> int {
    let fixed = ob_len_by_type(f, o, o.v.ty.d[v])
    if fixed != 0 { return fixed }
    // Writes keep the length: go down to what set it
    mut x = v
    while o.v.ln.d[x] == 0 && (o.v.k.d[x] == VK_STORE() || (o.v.k.d[x] == VK_MAKE() && o.v.a.d[x] != 0)) && o.v.a.d[x] != 0 { x = o.v.a.d[x] }
    if o.v.ln.d[x] != 0 { return o.v.ln.d[x] }
    if x != v { return ob_len(f, o, x) }
    let k = o.v.k.d[v]
    if k == VK_TERM() { return t_len(o.p, o.v.t.d[v]) }
    if k == VK_PUSH() { return t_add(o.p, ob_len(f, o, o.v.a.d[v]), t_int(o.p, 1)) }
    if k == VK_PART() { return o.v.c.d[v] }
    if k == VK_LIST() { return t_int(o.p, o.v.pool.d[o.v.a.d[v]]) }
    if k == VK_PICK() {
        let a = ob_len(f, o, o.v.b.d[v])
        let b = ob_len(f, o, o.v.c.d[v])
        return ob_term_if(o, o.v.a.d[v], a, b)
    }
    if k == VK_AT() { return ob_term(f, o, ob_at(f, o, ob_part(f, o, o.v.a.d[v], 0), o.v.b.d[v])) }
    let t = t_var(o.p, ob_name(o, NK_LEN(), o.v.a.d[v] * b2i(k == VK_FRESH()), 0), t_int(o.p, 0), t_int(o.p, 1 << LEN_BITS()))
    ob_new_unknown(o, v, 2, t)
    return t
}

// ---- parts -------------------------------------------------------------------------------------------------------
// Start of the parts of v in o.v.pool, 0 = it has none
fn ob_slots(mut f: Front, mut o: Ob, v: int) -> int {
    if o.v.sl.d[v] != 0 { return o.v.sl.d[v] }
    let n = ob_nparts(f, o, o.v.ty.d[v])
    if n == 0 { return 0 }
    ints_push(o.v.pool, n)
    let at = o.v.pool.n
    ints_room(o.v.pool, n)
    for i in irange(0, n) { ints_push(o.v.pool, 0) }
    o.v.sl.d[v] = at
    return at
}

fn ob_part(mut f: Front, mut o: Ob, v: int, k: int) -> int {
    if v == 0 { return 0 }
    let sl = ob_slots(f, o, v)
    if sl == 0 { return 0 }
    if k < 0 || k >= o.v.pool.d[sl - 1] { return 0 }
    if o.v.pool.d[sl + k] != 0 { return o.v.pool.d[sl + k] }
    // The part of a structure that was changed elsewhere is that of the structure before
    mut x = v
    mut r = 0
    while x != 0 && o.v.k.d[x] == VK_MAKE() && r == 0 {
        if o.v.sl.d[x] != 0 { r = o.v.pool.d[o.v.sl.d[x] + k] }
        if r == 0 { x = o.v.a.d[x] }
    }
    if r == 0 && x == 0 { return 0 }
    if r == 0 {
        o.x.deep += 1
        if o.x.deep > 200 { r = ob_fresh(o, ob_part_ty(f, o, o.v.ty.d[x], k), 0) ; o.x.bad = 1 } else {
            if x != v { r = ob_part(f, o, x, k) } else { r = ob_part_of(f, o, v, k) }
        }
        o.x.deep -= 1
    }
    o.v.pool.d[o.v.sl.d[v] + k] = r
    return r
}

fn ob_part_of(mut f: Front, mut o: Ob, v: int, k: int) -> int {
    let kind = o.v.k.d[v]
    let ty = o.v.ty.d[v]
    let a = o.v.a.d[v]
    let b = o.v.b.d[v]
    let c = o.v.c.d[v]
    if kind == VK_AT() {
        // parts of a run of runs begin with the lengths of the elements
        if ob_shape(f, o, ty) == SH_RUN() { return ob_at(f, o, ob_part(f, o, a, k + 1), b) }
        return ob_at(f, o, ob_part(f, o, a, k), b)
    }
    if kind == VK_PICK() { return ob_pick(f, o, a, ob_part(f, o, b, k), ob_part(f, o, c, k)) }
    if kind == VK_STORE() { return ob_store(f, o, ob_part(f, o, a, k), b, ob_elem_part(f, o, ty, c, k)) }
    if kind == VK_PUSH() { return ob_push(f, o, ob_part(f, o, a, k), ob_elem_part(f, o, ty, c, k)) }
    if kind == VK_PART() { return ob_cut(f, o, ob_part(f, o, a, k), b, c, 0) }
    if kind == VK_FILL() {
        let r = ob_val(o, VK_FILL(), ob_elem_part(f, o, ty, a, k), ob_len(f, o, v), 0, ob_part_ty(f, o, ty, k))
        let grown = ob_len(f, o, v)
        o.v.ln.d[r] = grown
        return r
    }
    if kind == VK_LIST() {
        let n = o.v.pool.d[a]
        let from = o.wk.n
        for i in irange(0, n) { ints_push(o.wk, ob_elem_part(f, o, ty, o.v.pool.d[a + 1 + i], k)) }
        return ob_list(o, from, ob_part_ty(f, o, ty, k))
    }
    // Part of something unknown: as old as the whole
    let pt = ob_part_ty(f, o, ty, k)
    let r = val_push(o.v, VK_FRESH(), ob_name(o, NK_PART(), a * b2i(kind == VK_FRESH()), ty * 4096 + min2(k, 4095)), 0, 0, pt, o.v.ag.d[v])
    if ob_shape(f, o, ty) == SH_RUN() { let grown = ob_len(f, o, v) ; o.v.ln.d[r] = grown }
    if o.v.og.d[v] != 0 { o.v.og.d[r] = ob_head_part(o, v, k) }
    return r
}

// What part k of a run of type ty takes from one element e
fn ob_elem_part(mut f: Front, mut o: Ob, ty: int, e: int, k: int) -> int {
    if e == 0 { return 0 }
    let et = ob_elem(f, o, ty)
    if ob_shape(f, o, et) != SH_RUN() { return ob_part(f, o, e, k) }
    if k == 0 { return ob_int(o, ob_len(f, o, e), ob_len_ty(f)) }
    return ob_part(f, o, e, k - 1)
}

// ---- making values --------------------------------------------------------------------------------------------------
// A value of type ty without parts yet; what is not put in later is a part of `from`
fn ob_make(mut f: Front, mut o: Ob, ty: int, from: int) -> int {
    let v = val_push(o.v, VK_MAKE(), from, 0, 0, ty, ob_age(o))
    ob_slots(f, o, v)
    if from != 0 { if ob_shape(f, o, ty) == SH_RUN() { let grown = ob_len(f, o, from) ; o.v.ln.d[v] = grown } }
    return v
}

fn ob_put(mut o: Ob, v: int, k: int, x: int) {
    let sl = o.v.sl.d[v]
    if sl != 0 { if k < o.v.pool.d[sl - 1] { o.v.pool.d[sl + k] = x } }
}

// v with part k replaced by x
fn ob_with(mut f: Front, mut o: Ob, v: int, k: int, x: int) -> int {
    if v == 0 { return 0 }
    if ob_part(f, o, v, k) == x { return v }
    let r = ob_make(f, o, o.v.ty.d[v], v)
    ob_put(o, r, k, x)
    return r
}

// Variant v of enum ty; its fields are put in afterwards
fn ob_variant_end(mut f: Front, mut o: Ob, ty: int, v: int) -> int {
    let table = o.sh.el.d[ty]
    if table == 0 { return 0 }
    return if v + 1 < o.sh.pool.d[table] { o.sh.pool.d[table + 2 + v] } else { ob_nparts(f, o, ty) }
}
fn ob_variant(mut f: Front, mut o: Ob, ty: int, v: int) -> int {
    if ob_shape(f, o, ty) == SH_INT() { return ob_const(o, v, ty) }
    let r = ob_make(f, o, ty, 0)
    ob_put(o, r, 0, ob_const(o, v, ob_tag_ty(f, ty)))
    // Its own parts are unknown until somebody says more. A part without a value belongs to another variant: a join takes it from the other way
    let at = ob_variant_at(f, o, ty, v)
    if at > 0 { for i in irange(at, min2(ob_variant_end(f, o, ty, v), ob_nparts(f, o, ty))) { ob_put(o, r, i, ob_fresh(o, ob_part_ty(f, o, ty, i), 0)) } }
    return r
}

fn ob_tag(mut f: Front, mut o: Ob, v: int) -> int {
    if v != 0 { if ob_shape(f, o, o.v.ty.d[v]) == SH_INT() { return ob_term(f, o, v) } }
    return ob_term(f, o, ob_part(f, o, v, 0))
}

// The run of the values o.wk[from ..], which are taken off
fn ob_list(mut o: Ob, from: int, ty: int) -> int {
    let at = ints_push(o.v.pool, o.wk.n - from)
    for i in irange(from, o.wk.n) { ints_push(o.v.pool, o.wk.d[i]) }
    o.wk.n = from
    return val_push(o.v, VK_LIST(), at, 0, 0, ty, ob_age(o))
}

fn ob_pick(mut f: Front, mut o: Ob, c: int, a: int, b: int) -> int {
    if a == b || b == 0 { return a }
    if a == 0 { return b }
    if c == f_true(o.p) { return a }
    if c == f_false(o.p) { return b }
    let ty = o.v.ty.d[a]
    let s = ob_shape(f, o, ty)
    if s == SH_FN() {
        // Two different closures: nobody can tell any more which one is called
        ob_escape(f, o, a)
        ob_escape(f, o, b)
        return ob_fresh(o, ty, 0)
    }
    if o.v.k.d[a] == VK_ALIAS() || o.v.k.d[b] == VK_ALIAS() { return ob_fresh(o, ty, 0) }
    return ob_val(o, VK_PICK(), c, a, b, ty)
}

// Element i of r
fn ob_at(mut f: Front, mut o: Ob, r: int, i: int) -> int {
    mut x = r
    mut j = i
    mut left = 200
    while x != 0 && left > 0 {
        left -= 1
        let k = o.v.k.d[x]
        if k == VK_STORE() {
            if ob_apart(o, j, o.v.b.d[x]) {
                if o.x.diff == 0 { return o.v.c.d[x] }
                x = o.v.a.d[x]
            } else {
                // A row of a grid: the prover has no writes for functions of two indices, so the two cases stand here
                if ob_shape(f, o, ob_elem(f, o, o.v.ty.d[x])) == SH_RUN() && o.x.deep < 4 {
                    o.x.deep += 1
                    let other = ob_at(f, o, o.v.a.d[x], j)
                    o.x.deep -= 1
                    return ob_pick(f, o, ob_eq(o, j, o.v.b.d[x]), o.v.c.d[x], other)
                }
                left = 0
            }
        } else {
            if k == VK_PART() {
                j = t_add(o.p, o.v.b.d[x], j)
                x = o.v.a.d[x]
            } else {
                if k == VK_FILL() { return o.v.a.d[x] }
                if k == VK_PUSH() {
                    if j == ob_len(f, o, o.v.a.d[x]) { return o.v.c.d[x] }
                }
                if k == VK_LIST() && ob_is_num(o, j) {
                    let n = ob_num(o, j)
                    if n >= 0 && n < o.v.pool.d[o.v.a.d[x]] { return o.v.pool.d[o.v.a.d[x] + 1 + n] }
                }
                left = 0
            }
        }
    }
    if x == 0 { return 0 }
    return ob_val(o, VK_AT(), x, j, 0, ob_elem(f, o, o.v.ty.d[x]))
}

// r after its element i became e
fn ob_store(mut f: Front, mut o: Ob, r: int, i: int, e: int) -> int {
    if r == 0 { return 0 }
    if e != 0 { if o.v.k.d[e] == VK_AT() { if o.v.a.d[e] == r && o.v.b.d[e] == i { return r } } }
    ob_escape(f, o, e)
    return ob_val(o, VK_STORE(), r, i, e, o.v.ty.d[r])
}

fn ob_push(mut f: Front, mut o: Ob, r: int, e: int) -> int {
    if r == 0 { return 0 }
    ob_escape(f, o, e)
    return ob_val(o, VK_PUSH(), r, 0, e, o.v.ty.d[r])
}

// n elements of r from `from` on; ty = type of the result, 0 = that of r
fn ob_cut(mut f: Front, mut o: Ob, r: int, from: int, n: int, ty: int) -> int {
    if r == 0 { return 0 }
    mut t = ty
    if t == 0 { t = o.v.ty.d[r] }
    if from == t_int(o.p, 0) && n == ob_len(f, o, r) && t == o.v.ty.d[r] { return r }
    return ob_val(o, VK_PART(), r, from, n, t)
}

// ---- comparing ----------------------------------------------------------------------------------------------------------
// a == b for values of type ty; deep = how many levels may still be taken apart
fn ob_same(mut f: Front, mut o: Ob, ty: int, a: int, b: int, deep: int) -> int {
    let s = ob_shape(f, o, ty)
    if s == SH_FLOAT() { return ob_float_compare(f, o, OP_EQ(), a, b) }
    if a == b && a != 0 && !ob_eq_strange(f, o, ty) { return f_true(o.p) }
    if s == SH_INT() && !ob_own_eq(f, o, ty) { return ob_eq(o, ob_term(f, o, a), ob_term(f, o, b)) }
    if deep <= 0 || a == 0 || b == 0 || ob_own_eq(f, o, ty) { return ob_maybe(o) }
    if s == SH_PARTS() {
        mut r = f_true(o.p)
        for i in irange(0, ob_nparts(f, o, ty)) { r = f_and(o.p, r, ob_same(f, o, ob_part_ty(f, o, ty, i), ob_part(f, o, a, i), ob_part(f, o, b, i), deep - 1)) }
        return r
    }
    if s == SH_ENUM() { return ob_same_enum(f, o, ty, a, b, deep) }
    if s == SH_RUN() {
        let n = ob_len(f, o, a)
        let same = ob_eq(o, n, ob_len(f, o, b))
        let e = ob_elem(f, o, ty)
        if ob_shape(f, o, e) != SH_INT() || ob_own_eq(f, o, e) { return f_and(o.p, same, ob_maybe(o)) }
        if ob_is_num(o, n) && ob_num(o, n) <= 16 {
            mut r = same
            for j in irange(0, ob_num(o, n)) {
                let at = t_int(o.p, j)
                r = f_and(o.p, r, ob_eq(o, ob_term(f, o, ob_at(f, o, a, at)), ob_term(f, o, ob_at(f, o, b, at))))
            }
            return r
        }
        let i = t_idx(o.p, 0)
        let x = ob_term(f, o, ob_at(f, o, a, i))
        let y = ob_term(f, o, ob_at(f, o, b, i))
        return f_and(o.p, same, f_all(o.p, i, t_int(o.p, 0), n, ob_eq(o, x, y)))
    }
    if s == SH_THING() && f.ty.kind.d[ty] == K_PAR() { return ob_pred(o, o.k.same, ob_term(f, o, a), ob_term(f, o, b)) }
    return ob_maybe(o)
}

fn ob_same_enum(mut f: Front, mut o: Ob, ty: int, a: int, b: int, deep: int) -> int {
    let x = ob_tag(f, o, a)
    mut r = ob_eq(o, x, ob_tag(f, o, b))
    let n = ob_variants(f, o, ty)
    if n > 12 { return f_and(o.p, r, ob_maybe(o)) }
    for v in irange(0, n) {
        let from = ob_variant_at(f, o, ty, v)
        let to = if v + 1 < n { ob_variant_at(f, o, ty, v + 1) } else { ob_nparts(f, o, ty) }
        mut fields = f_true(o.p)
        for i in irange(from, to) { fields = f_and(o.p, fields, ob_same(f, o, ob_part_ty(f, o, ty, i), ob_part(f, o, a, i), ob_part(f, o, b, i), deep - 1)) }
        if fields != f_true(o.p) { r = f_and(o.p, r, f_implies(o.p, ob_eq(o, x, t_int(o.p, v)), fields)) }
    }
    return r
}

// A relation between two things the prover knows nothing about, except that equal arguments give equal answers
fn ob_pred(mut o: Ob, g: int, x: int, y: int) -> int { return f_nonzero(o.p, t_app2(o.p, g, x, y)) }

// A truth value nobody knows
fn ob_maybe(mut o: Ob) -> int {
    if o.x.nq > 0 { o.x.bad = 1 }
    return f_nonzero(o.p, t_var(o.p, ob_name(o, 0, 0, 0), t_int(o.p, 0), t_int(o.p, 1)))
}

// May a value of this type differ from itself? NaN does, and so may everything with an == of its own
fn ob_eq_strange(mut f: Front, mut o: Ob, ty: int) -> bool { return ob_type_has(f, o, ty, TB_STRANGE()) }

// ---- what stands anywhere inside of a type ---------------------------------------------------------------------------------------------
// Asked once for each type, not once for each way to it: a type may contain itself
fn TB_FN() -> int { return 0 }        // a closure, in fields and variants
fn TB_STRANGE() -> int { return 1 }   // a value that may differ from itself: floats, an == of its own, what is only known by name
fn TB_PLACE() -> int { return 2 }     // a second name for a place
fn ob_type_has(mut f: Front, mut o: Ob, ty: int, what: int) -> bool {
    while o.sh.has.n <= ty * 3 + 3 { ints_push(o.sh.has, 0) }
    let known = o.sh.has.d[ty * 3 + what]
    if known != 0 { return known == 2 }
    let from = o.wk.n
    ints_push(o.wk, ty)
    mut found = false
    mut i = from
    // A plain search: every type once
    while i < o.wk.n && !found {
        let t = o.wk.d[i]
        i += 1
        let s = ob_shape(f, o, t)
        let k = f.ty.kind.d[t]
        if what == TB_FN() { found = s == SH_FN() }
        if what == TB_STRANGE() { found = s == SH_FLOAT() || ob_own_eq(f, o, t) || (s != SH_INT() && s != SH_RUN() && s != SH_PARTS() && s != SH_ENUM()) }
        if what == TB_PLACE() { found = k == K_MUT() || k == K_MRUN() }
        if !found {
            if s == SH_RUN() && what == TB_STRANGE() { let e = ob_elem(f, o, t) ; ob_type_next(o, from, e) }
            if s == SH_PARTS() || s == SH_ENUM() { for p in irange(0, ob_nparts(f, o, t)) { let q = ob_part_ty(f, o, t, p) ; ob_type_next(o, from, q) } }
        }
    }
    // What cannot be found from here cannot be found from anything that was seen on the way either
    while o.sh.has.n <= (f.ty.kind.n + 1) * 3 { ints_push(o.sh.has, 0) }
    if found { o.sh.has.d[ty * 3 + what] = 2 } else { for j in irange(from, o.wk.n) { o.sh.has.d[o.wk.d[j] * 3 + what] = 1 } }
    o.wk.n = from
    return found
}
fn ob_type_next(mut o: Ob, from: int, ty: int) {
    for i in irange(from, o.wk.n) { if o.wk.d[i] == ty { return } }
    ints_push(o.wk, ty)
}

// Has the type its own idea of == or of <?
fn ob_own_order(mut f: Front, mut o: Ob, ty: int) -> bool {
    if ob_own_eq(f, o, ty) { return true }
    if f.ty.kind.d[ty] != K_NOM() { return false }
    let d = f.lang.d[LANG_ORD()]
    if d == 0 { return false }
    let mark = o.tmp2.n
    let found = impl_find(f, ty_make(f.ty, K_TRAIT(), d, 0), ty, o.tmp2) > 0
    o.tmp2.n = mark
    return found
}

// Has the type its own idea of ==?
fn ob_own_eq(mut f: Front, mut o: Ob, ty: int) -> bool {
    if f.ty.kind.d[ty] != K_NOM() { return false }
    let eq = f.lang.d[LANG_EQ()]
    if eq == 0 { return false }
    let mark = o.tmp2.n
    let m = impl_find(f, ty_make(f.ty, K_TRAIT(), eq, 0), ty, o.tmp2)
    o.tmp2.n = mark
    if m <= 0 { return false }
    // An impl of the library without functions (List, String, str) says that the built-in comparison counts
    return pkg_of(f, m) != 1 || list_len(f.ast, dec(f.ast, f.de.node.d[m], R_ITEMS())) > 0
}
