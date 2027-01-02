// Patterns: types, bindings, and the two questions of a `match`: is every value covered, can every arm be reached?
//
// check_pattern walks over the tree and gives types and variables. For the questions the patterns are copied into a
// small table (Pats) without names, and one function answers both: pm_solve looks for values that match the last
// row of a matrix and none of the rows above it. For an arm these are the values that only it catches; for a row of
// blanks the values nobody catches. (L. Maranget, Warnings for pattern matching, 2007.)

struct Pats {
    k: Ints, a: Ints, b: Ints, n: Ints, ty: Ints, args: Ints,   // patterns PK_*
    rows: Ints,                                                 // matrices, one above the other
    wit: Ints,                                                  // rows of patterns that were found
    seen: Ints, order: Ints, steps: int, limit: int,
    known: bool                                                 // the last constant that pm_int read has a value
}

fn PK_WILD() -> int { return 0 }
fn PK_CON() -> int { return 1 }      // a = number of the constructor, b = start of the parts in args, n = how many
fn PK_RANGE() -> int { return 2 }    // a..b, both included, in an order in which u64 is shifted by 2^63
fn PK_VALUE() -> int { return 3 }    // a = number of a text or the bits of a float
fn PK_RUN() -> int { return 4 }      // b, n parts; a = -1: exactly n elements, else the first a stand in front, the rest behind
fn PK_OR() -> int { return 5 }       // b, n alternatives

fn pats_new() -> Pats {
    mut p = Pats { k: ints_new(256), a: ints_new(256), b: ints_new(256), n: ints_new(256), ty: ints_new(256), args: ints_new(256),
                   rows: ints_new(1024), wit: ints_new(64), seen: ints_new(256), order: ints_new(64), steps: 0, limit: 0, known: true }
    pat_new(p, 0, 0, 0, 0, 0)
    return p
}

fn pat_new(mut p: Pats, k: int, a: int, b: int, n: int, ty: int) -> int {
    let i = ints_push(p.k, k)
    ints_push(p.a, a)
    ints_push(p.b, b)
    ints_push(p.n, n)
    ints_push(p.ty, ty)
    return i
}

// ---- types and names ----------------------------------------------------------------------------------
// Pattern p looks at a value of type ty; v = node of that value for messages, or 0. True: it matches every value
fn check_pattern(mut f: Front, mut c: Check, p: int, ty: int, v: int) -> bool {
    let before = c.patlo
    let orm = c.orm
    c.patlo = f.lo.name.n
    c.orm = 0
    let sure = pat(f, c, p, ty, v)
    c.patlo = before
    c.orm = orm
    return sure
}

fn pat(mut f: Front, mut c: Check, p: int, ty: int, v: int) -> bool {
    let k = f.ast.k.d[p]
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] == K_MUT() && k != P_BIND() && k != P_WILD() {
        // An element that is a place: its parts are places too
        let before = c.patmu
        c.patmu = 1
        let sure = pat(f, c, p, f.ty.a.d[t], v)
        c.patmu = before
        return sure
    }
    typed(f, c, p, t)
    if k == P_BIND() { return pat_bind(f, c, p, t, v) }
    if k == P_WILD() { return true }
    if k == P_LIT() { return pat_literal(f, c, p, t, v) }
    if k == P_CTOR() { return pat_ctor(f, c, p, t, v) }
    if k == P_TUPLE() { return pat_tuple(f, c, p, t, v) }
    if k == P_OR() { return pat_or(f, c, p, t, v) }
    if k == P_RANGE() { return pat_range(f, c, p, t, v) }
    if k == P_RUN() { return pat_run(f, c, p, t, v) }
    return true
}

// A name: a variant without fields, a constant, or a new variable
fn pat_bind(mut f: Front, mut c: Check, p: int, t: int, v: int) -> bool {
    let name = f.ast.a.d[p]
    let inner = f.ast.b.d[p]
    let mu = f.ast.c.d[p]
    ints_close(f, t, 0)
    let first = f.nm.text.d[f.nm.start.d[name]]
    let capital = first >= 65 && first <= 90
    if inner == 0 && mu == 0 && (capital || f.ty.kind.d[t] == K_NOM()) {
        let r = pat_name(f, c, p, name, t, capital, v)
        if r != 0 { return r == 2 }
    }
    mut sure = true
    // A part that the value lends (split, get_two): the name stands for the place
    let lent = f.ty.kind.d[t] == K_MUT() || f.ty.kind.d[t] == K_MRUN()
    mut vt = t
    if f.ty.kind.d[t] == K_MUT() { vt = ty_head(f.ty, f.ty.a.d[t]) }
    if c.orm == 1 {
        // In a further alternative every name must be one of the first alternative
        let old = c.vis.d[name]
        if old >= c.patlo && old != 0 {
            f.ast.rf.d[p] = ref_make(RK_LOCAL(), old)
            let want = ty_head(f.ty, f.lo.ty.d[old])
            if want != vt { if !unify(f, want, vt) && want != TY_ERR() && t != TY_ERR() { msg_or_types(f, c, p, old, want, t) } }
        } else { msg_or_names(f, c, p, name) }
    } else {
        let twice = c.vis.d[name]
        if twice >= c.patlo && twice != 0 && name != 0 { msg_bound_twice(f, c, p, name, twice) }
        mut kind = pat_kind(c)
        if lent { kind = LK_PLACE() }
        let x = local_new(f, c, name, p, vt, bor(bor(mu, c.patmu), b2i(lent)), kind)
        local_show(f, c, x)
        f.ast.rf.d[p] = ref_make(RK_LOCAL(), x)
    }
    if inner != 0 { sure = pat(f, c, inner, t, v) }
    return sure
}

// Names of a pattern on a place that may change are second names of its parts
fn pat_kind(c: Check) -> int {
    if c.patmu != 0 { return LK_PLACE() }
    return LK_VAR()
}

// 0 = the name is a new variable, 1 = variant or constant, 2 = the only variant of its enum
fn pat_name(mut f: Front, mut c: Check, p: int, name: int, t: int, capital: bool, v: int) -> int {
    if f.ty.kind.d[t] == K_NOM() {
        let d = f.ty.a.d[t]
        if f.de.kind.d[d] == D_ENUM() {
            let i = variant_find(f, d, name)
            if i >= 0 {
                sig(f, d)
                f.ast.rf.d[p] = ref_make(RK_VARIANT(), i)
                if variant_fields(f, d, i) > 0 { msg_pat_fields(f, c, p, d, i) }
                return 1 + b2i(info(f, d, I_NFIELDS()) == 1)
            }
        }
    }
    if !capital { return 0 }
    let mark = diags_mark(f)
    let r = name_find(f, c.module, name, f.ast.at.d[p])
    if r <= 0 { diags_drop(f, mark) }
    if r > 0 && rk(r) == RK_DECL() {
        let d = rnum(r)
        if f.de.kind.d[d] == D_CONST() {
            sig(f, d)
            f.ast.rf.d[p] = r
            let ct = ty_head(f.ty, info(f, d, I_RESULT()))
            if t != TY_ERR() && ct != t && !(is_number(f, t) && is_int_ty(ct)) && !unify(f, ct, t) { msg_pattern(f, c, p, t, v, ct) }
            return 1
        }
    }
    if r > 0 && rk(r) == RK_VARIANT() {
        // A variant of another type than the value has
        let e = variant_decl(rnum(r))
        if var_class(f, t) == VC_ANY() {
            let et = enum_fresh(f, e, p)
            unify(f, t, et)
            return pat_name(f, c, p, name, ty_head(f.ty, et), capital, v)
        }
        if t != TY_ERR() {
            let e2 = enum_fresh(f, e, p)
            msg_pattern(f, c, p, t, v, e2)
            vars_error(f, e2)
        }
        return 1
    }
    if t != TY_ERR() && f.ty.kind.d[t] == K_NOM() && f.de.kind.d[f.ty.a.d[t]] == D_ENUM() && !is_opt(f, t) && !is_res(f, t) {
        msg_no_variant(f, c, p, name, f.ty.a.d[t], f.ast.at.d[p])
        return 1
    }
    return 0
}

fn variant_fields(f: Front, d: int, i: int) -> int { return f.de.pool.d[info(f, d, I_FIELDS()) + i * VI_SIZE() + VI_NFIELDS()] }

// The type of an enum or structure with unknown arguments
fn enum_fresh(mut f: Front, d: int, n: int) -> int {
    sig(f, d)
    let pars = info(f, d, I_GENS())
    if pars == 0 { return ty_make(f.ty, K_NOM(), d, 0) }
    return ty_make(f.ty, K_NOM(), d, args_unknown(f, pars, f.ast.at.d[n]))
}

fn pat_literal(mut f: Front, mut c: Check, p: int, t: int, v: int) -> bool {
    let x = f.ast.a.d[p]
    if f.ast.k.d[x] == N_NONE() {
        typed(f, c, x, t)
        if is_opt(f, t) || t == TY_ERR() { return false }
        if var_class(f, t) == VC_ANY() { unify(f, t, nom1(f, LANG_OPTION(), fresh(f, VC_ANY(), p))) ; return false }
        msg_pattern(f, c, p, t, v, nom1(f, LANG_OPTION(), TY_ERR()))
        return false
    }
    let u = ty_head(f.ty, check_hint(f, c, x, t))
    if t == TY_ERR() || u == TY_ERR() || t == u { return false }
    if is_number(f, t) && is_number(f, u) {
        if common_type(f, t, u) != 0 { convert(f, c, x, u, t, WHY_LITERAL(), v) ; return false }
    }
    if is_string(f, t) && u == TY_STR() { return false }
    if t == TY_CHAR() && u == TY_STR() && f.ast.b.d[x] > 0 && f.ast.b.d[x] < 5 { msg_char_text(f, c, x) ; return false }
    if var_class(f, t) == VC_ANY() { unify(f, t, u) ; return false }
    msg_pattern(f, c, p, t, v, u)
    return false
}

fn pat_range(mut f: Front, mut c: Check, p: int, t: int, v: int) -> bool {
    for i in irange(0, 2) {
        mut x = f.ast.a.d[p]
        if i == 1 { x = f.ast.b.d[p] }
        if x != 0 {
            let u = ty_head(f.ty, check_hint(f, c, x, t))
            if t != u && t != TY_ERR() && u != TY_ERR() {
                if is_int_ty(t) && var_class(f, u) == VC_INT() { convert(f, c, x, u, t, WHY_LITERAL(), v) } else {
                    msg_pattern(f, c, p, t, v, u)
                    return false
                }
            }
        }
    }
    if !is_int_ty(t) && t != TY_CHAR() && t != TY_ERR() && var_class(f, t) != VC_INT() && !is_float_ty(t) { msg_pattern(f, c, p, t, v, TY_INT()) }
    return false
}

fn pat_tuple(mut f: Front, mut c: Check, p: int, t: int, v: int) -> bool {
    let list = f.ast.a.d[p]
    let n = list_len(f.ast, list)
    mut items = 0
    if f.ty.kind.d[t] == K_TUPLE() { items = f.ty.a.d[t] }
    if items == 0 && var_class(f, t) == VC_ANY() {
        let base = f.ix.stk.n
        for i in irange(0, n) { ints_push(f.ix.stk, fresh(f, VC_ANY(), p)) }
        items = stk_list(f, base)
        unify(f, t, ty_make(f.ty, K_TUPLE(), items, 0))
    }
    if n == 0 && t == TY_UNIT() { return true }
    if tl_len(f.ty, items) != n {
        if t != TY_ERR() { msg_pat_tuple(f, c, p, t, v, n) }
        items = 0
    }
    mut sure = true
    for j in irange(0, n) {
        mut it = TY_ERR()
        if items != 0 { it = tl_at(f.ty, items, j) }
        if !pat(f, c, list_at(f.ast, list, j), it, 0) { sure = false }
    }
    return sure || t == TY_ERR()
}

// All alternatives bind the same names with the same types
fn pat_or(mut f: Front, mut c: Check, p: int, t: int, v: int) -> bool {
    let list = f.ast.a.d[p]
    let n = list_len(f.ast, list)
    let orm = c.orm
    mut sure = false
    let names = c.out.n
    for i in irange(0, n) {
        let q = list_at(f.ast, list, i)
        if i > 0 { c.orm = 1 }
        if pat(f, c, q, t, v) { sure = true }
        let from = c.out.n
        pat_names(f, c, q)
        if i == 0 { sort_ints(c.out, names) } else {
            sort_ints(c.out, from)
            or_compare(f, c, q, list_at(f.ast, list, 0), names, from)
            c.out.n = from
        }
    }
    c.out.n = names
    c.orm = orm
    return sure
}

// The locals a pattern binds, appended to c.out
fn pat_names(f: Front, mut c: Check, p: int) {
    let k = f.ast.k.d[p]
    if k == P_BIND() {
        if rk(f.ast.rf.d[p]) == RK_LOCAL() { ints_push(c.out, rnum(f.ast.rf.d[p])) }
        if f.ast.b.d[p] != 0 { pat_names(f, c, f.ast.b.d[p]) }
        return
    }
    if k == P_CTOR() {
        let args = f.ast.b.d[p]
        for i in irange(0, list_len(f.ast, args)) { pat_names(f, c, f.ast.a.d[list_at(f.ast, args, i)]) }
        return
    }
    if k == P_TUPLE() || k == P_RUN() {
        let l1 = f.ast.a.d[p]
        for j in irange(0, list_len(f.ast, l1)) { pat_names(f, c, list_at(f.ast, l1, j)) }
    }
    if k == P_OR() { if list_len(f.ast, f.ast.a.d[p]) > 0 { pat_names(f, c, list_at(f.ast, f.ast.a.d[p], 0)) } }
    if k == P_RUN() {
        let l2 = f.ast.b.d[p]
        for m in irange(0, list_len(f.ast, l2)) { pat_names(f, c, list_at(f.ast, l2, m)) }
        if rk(f.ast.rf.d[p]) == RK_LOCAL() { ints_push(c.out, rnum(f.ast.rf.d[p])) }
    }
}

fn sort_ints(mut v: Ints, from: int) {
    for i in irange(from + 1, v.n) {
        let x = v.d[i]
        mut j = i - 1
        while j >= from && v.d[j] > x {
            v.d[j + 1] = v.d[j]
            j -= 1
        }
        v.d[j + 1] = x
    }
}

fn or_compare(mut f: Front, mut c: Check, q: int, first: int, a: int, b: int) {
    let na = b - a
    let nb = c.out.n - b
    for i in irange(0, na) {
        let x = c.out.d[a + i]
        mut found = false
        for j in irange(0, nb) { if c.out.d[b + j] == x { found = true } }
        if !found { msg_or_missing(f, c, q, first, x) ; return }
    }
}

// Circle(r), Shape.Circle(r), Point(x: a, ..)
fn pat_ctor(mut f: Front, mut c: Check, p: int, t: int, v: int) -> bool {
    let path = f.ast.a.d[p]
    let args = f.ast.b.d[p]
    let name = last_name(f, path)
    if f.ty.kind.d[t] == K_NOM() {
        let d = f.ty.a.d[t]
        if path != 0 && f.de.kind.d[d] == D_ENUM() {
            sig(f, d)
            let i = variant_find(f, d, name)
            if i >= 0 && path_fits(f, c, path, d) {
                f.ast.rf.d[p] = ref_make(RK_VARIANT(), i)
                let vi = info(f, d, I_FIELDS()) + i * VI_SIZE()
                pat_fields(f, c, p, args, t, d, f.de.pool.d[vi + VI_FIELDS()], f.de.pool.d[vi + VI_NFIELDS()])
                return pat_fields_sure(f, c, args) && info(f, d, I_NFIELDS()) == 1
            }
        }
        if f.de.kind.d[d] == D_STRUCT() && (path == 0 || f.de.name.d[d] == name) {
            sig(f, d)
            f.ast.rf.d[p] = RK_NEW()
            pat_fields(f, c, p, args, t, d, info(f, d, I_FIELDS()), info(f, d, I_NFIELDS()))
            return pat_fields_sure(f, c, args)
        }
    }
    if path == 0 {
        if t != TY_ERR() { msg_pattern(f, c, p, t, v, 0) }
        for i in irange(0, list_len(f.ast, args)) { pat(f, c, f.ast.a.d[list_at(f.ast, args, i)], TY_ERR(), 0) }
        return false
    }
    return pat_ctor_other(f, c, p, path, args, name, t, v)
}

// Is what stands before the dot the enum of the value?
fn path_fits(mut f: Front, c: Check, path: int, d: int) -> bool {
    if f.ast.k.d[path] != N_FIELD() { return true }
    let x = type_path(f, f.ast.a.d[path], ck_place(c))
    if x == 0 { return true }
    let h = ty_head(f.ty, x)
    return f.ty.kind.d[h] == K_NOM() && f.ty.a.d[h] == d
}

// The declaration whose names are visible, in the form path_find wants
fn ck_place(c: Check) -> int {
    if c.d > 0 { return c.d }
    return 0 - 1 - c.module
}

// The constructor does not belong to the type of the value, or the type is unknown
fn pat_ctor_other(mut f: Front, mut c: Check, p: int, path: int, args: int, name: int, t: int, v: int) -> bool {
    let r = path_find(f, path, ck_place(c))
    mut e = 0
    if r > 0 && t != TY_ERR() && rk(r) == RK_VARIANT() { e = enum_fresh(f, variant_decl(rnum(r)), p) }
    if r > 0 && t != TY_ERR() && rk(r) == RK_TYPE() {
        let h = ty_head(f.ty, rnum(r))
        if f.ty.kind.d[h] == K_NOM() { if f.de.kind.d[f.ty.a.d[h]] == D_STRUCT() { e = enum_fresh(f, f.ty.a.d[h], p) } }
    }
    if e != 0 && var_class(f, t) == VC_ANY() {
        unify(f, t, e)
        return pat_ctor(f, c, p, ty_head(f.ty, e), v)
    }
    if t != TY_ERR() && r >= 0 {
        if e != 0 { msg_pattern(f, c, p, t, v, e) ; vars_error(f, e) } else {
            if f.ty.kind.d[t] == K_NOM() && f.de.kind.d[f.ty.a.d[t]] == D_ENUM() { msg_no_variant(f, c, p, name, f.ty.a.d[t], f.ast.to.d[path] - f.nm.size.d[name]) } else {
                msg_pattern(f, c, p, t, v, 0)
            }
        }
    }
    for i in irange(0, list_len(f.ast, args)) { pat(f, c, f.ast.a.d[list_at(f.ast, args, i)], TY_ERR(), 0) }
    return false
}

// The patterns in the parentheses against nf fields that start at `fields`
fn pat_fields(mut f: Front, mut c: Check, p: int, args: int, t: int, d: int, fields: int, nf: int) {
    let n = list_len(f.ast, args)
    let from = c.pm.seen.n
    for i in irange(0, nf) { ints_push(c.pm.seen, 0) }
    mut extra = false
    for j in irange(0, n) {
        let a = list_at(f.ast, args, j)
        let q = f.ast.a.d[a]
        let name = f.ast.b.d[a]
        mut k = j
        if name != 0 {
            k = 0 - 1
            for m in irange(0, nf) { if f.de.pool.d[fields + m * FI_SIZE() + FI_NAME()] == name { k = m } }
            if k < 0 { k = msg_pat_field(f, c, a, name, t, fields, nf) }
        } else {
            if j >= nf { k = 0 - 1 ; extra = true }
        }
        mut ft = TY_ERR()
        if k >= 0 {
            let r = fields + k * FI_SIZE()
            if c.pm.seen.d[from + k] != 0 { msg_part_twice(f, c, a, f.de.pool.d[r + FI_NAME()]) }
            if !field_near(f, c, d, r) { msg_hidden(f, c, a, d, r) }
            else { ft = field_type(f, t, d, r) }
            f.ast.rf.d[a] = ref_make(RK_FIELD(), k)
            c.pm.seen.d[from + k] = 1
        }
        pat(f, c, q, ft, 0)
    }
    mut missing = 0
    if f.ast.c.d[p] == 0 { for x in irange(0, nf) { if c.pm.seen.d[from + x] == 0 { missing += 1 } } }
    if extra || missing > 0 { msg_pat_count(f, c, p, d, fields, nf, from) }
    c.pm.seen.n = from
}

fn pat_fields_sure(f: Front, c: Check, args: int) -> bool {
    for i in irange(0, list_len(f.ast, args)) { if !pat_sure(f, f.ast.a.d[list_at(f.ast, args, i)]) { return false } }
    return true
}

// Does a pattern that was checked already match every value?
fn pat_sure(f: Front, p: int) -> bool {
    let k = f.ast.k.d[p]
    if k == P_WILD() { return true }
    if k == P_BIND() {
        let r = rk(f.ast.rf.d[p])
        if r == RK_VARIANT() { return only_variant(f, f.ast.ty.d[p]) }
        if r == RK_DECL() { return false }
        return f.ast.b.d[p] == 0 || pat_sure(f, f.ast.b.d[p])
    }
    if k == P_TUPLE() {
        let list = f.ast.a.d[p]
        for i in irange(0, list_len(f.ast, list)) { if !pat_sure(f, list_at(f.ast, list, i)) { return false } }
        return true
    }
    if k == P_CTOR() {
        if rk(f.ast.rf.d[p]) == RK_VARIANT() && !only_variant(f, f.ast.ty.d[p]) { return false }
        let args = f.ast.b.d[p]
        for j in irange(0, list_len(f.ast, args)) { if !pat_sure(f, f.ast.a.d[list_at(f.ast, args, j)]) { return false } }
        return true
    }
    if k == P_OR() {
        let alts = f.ast.a.d[p]
        for m in irange(0, list_len(f.ast, alts)) { if pat_sure(f, list_at(f.ast, alts, m)) { return true } }
    }
    if k == P_RUN() { return f.ast.a.d[p] == 0 && f.ast.b.d[p] == 0 && f.ast.c.d[p] == 1 }
    return false
}

fn only_variant(f: Front, ty: int) -> bool {
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] != K_NOM() { return false }
    let d = f.ty.a.d[t]
    return f.de.kind.d[d] == D_ENUM() && info(f, d, I_NFIELDS()) == 1
}

// [a, b, .., z]: rf of the node is the variable for the middle
fn pat_run(mut f: Front, mut c: Check, p: int, t: int, v: int) -> bool {
    mut e = elem_of(f, t)
    if e == 0 && var_class(f, t) == VC_ANY() {
        // A pattern only looks at the elements. Keep the owning List and its
        // item type when Gather has supplied one, just as a run argument does.
        let d = default_of(f, t)
        if d != 0 && is_list(f, ty_head(f.ty, d)) && unify(f, t, d) {
            e = elem_of(f, t)
        } else {
            e = fresh(f, VC_ANY(), p)
            unify(f, t, ty_run(f.ty, e))
        }
    }
    if e == 0 {
        if t != TY_ERR() { msg_pattern(f, c, p, t, v, ty_run(f.ty, TY_ERR())) }
        e = TY_ERR()
    }
    let l1 = f.ast.a.d[p]
    let l2 = f.ast.b.d[p]
    // An array has as many elements as its type says
    let count = list_len(f.ast, l1) + list_len(f.ast, l2)
    let open1 = f.ast.c.d[p] != 0
    mut size = 0 - 1
    if f.ty.kind.d[t] == K_ARR() { let sz = ty_head(f.ty, f.ty.b.d[t]) ; if f.ty.kind.d[sz] == K_NUM() { size = f.ty.a.d[sz] } }
    let wrong = size >= 0 && (count > size || (count < size && !open1))
    if wrong { msg_pat_size(f, c, p, t, count, size) }
    mut sure = true
    for i in irange(0, list_len(f.ast, l1)) { if !pat(f, c, list_at(f.ast, l1, i), e, 0) { sure = false } }
    let name = f.ast.d.d[p]
    if f.ast.c.d[p] != 0 && name != 0 {
        mut middle = K_RUN()
        if c.patmu != 0 { middle = K_MRUN() }
        let x = local_new(f, c, name, p, ty_make(f.ty, middle, e, 0), c.patmu, pat_kind(c))
        local_show(f, c, x)
        f.ast.rf.d[p] = ref_make(RK_LOCAL(), x)
    }
    for j in irange(0, list_len(f.ast, l2)) { if !pat(f, c, list_at(f.ast, l2, j), e, 0) { sure = false } }
    if size >= 0 { return sure || wrong }
    return l1 == 0 && l2 == 0 && open1
}

// ---- the table without names ------------------------------------------------------------------------------
fn pm_of(mut f: Front, mut c: Check, p: int) -> int {
    let k = f.ast.k.d[p]
    let t = ty_head(f.ty, f.ast.ty.d[p])
    if k == P_BIND() {
        let r = f.ast.rf.d[p]
        if rk(r) == RK_VARIANT() { return pat_new(c.pm, PK_CON(), rnum(r), 0, 0, t) }
        if rk(r) == RK_DECL() { return pm_name(f, c, rnum(r), t) }
        if f.ast.b.d[p] != 0 { return pm_of(f, c, f.ast.b.d[p]) }
        return 0
    }
    if k == P_CTOR() { return pm_ctor(f, c, p, t) }
    if k == P_LIT() { return pm_literal(f, c, f.ast.a.d[p], t) }
    if k == P_RANGE() { return pm_range(f, c, p, t) }
    let from = c.work.n
    if k == P_TUPLE() {
        pm_list(f, c, f.ast.a.d[p])
        return pm_group(c, PK_CON(), 0, from, t)
    }
    if k == P_OR() {
        pm_list(f, c, f.ast.a.d[p])
        return pm_group(c, PK_OR(), 0, from, t)
    }
    if k == P_RUN() {
        pm_list(f, c, f.ast.a.d[p])
        mut front = c.work.n - from
        pm_list(f, c, f.ast.b.d[p])
        if f.ast.c.d[p] == 0 { front = 0 - 1 }
        return pm_group(c, PK_RUN(), front, from, t)
    }
    return 0
}

// A constant by its name
fn pm_name(mut f: Front, mut c: Check, d: int, t: int) -> int {
    let x = dec(f.ast, f.de.node.d[d], R_BODY())
    if is_int_ty(t) && x != 0 {
        let v = pm_int(f, c, x, t)
        if c.pm.known { return pat_new(c.pm, PK_RANGE(), v, v, 0, t) }
    }
    if x != 0 { if f.ast.k.d[x] == N_STR() || f.ast.k.d[x] == N_CHAR() || f.ast.k.d[x] == N_BOOL() { return pm_literal(f, c, x, t) } }
    return pat_new(c.pm, PK_VALUE(), 0 - d, 0, 0, t)
}

fn pm_list(mut f: Front, mut c: Check, list: int) {
    for i in irange(0, list_len(f.ast, list)) { ints_push(c.work, pm_of(f, c, list_at(f.ast, list, i))) }
}

fn pm_group(mut c: Check, k: int, a: int, from: int, t: int) -> int {
    let at = c.pm.args.n
    let n = c.work.n - from
    for i in irange(from, c.work.n) { ints_push(c.pm.args, c.work.d[i]) }
    c.work.n = from
    return pat_new(c.pm, k, a, at, n, t)
}

fn pm_ctor(mut f: Front, mut c: Check, p: int, t: int) -> int {
    if f.ty.kind.d[t] != K_NOM() || f.ast.rf.d[p] == 0 { return 0 }
    let d = f.ty.a.d[t]
    mut number = 0
    mut nf = info(f, d, I_NFIELDS())
    if rk(f.ast.rf.d[p]) == RK_VARIANT() {
        number = rnum(f.ast.rf.d[p])
        nf = variant_fields(f, d, number)
    }
    let from = c.work.n
    for i in irange(0, nf) { ints_push(c.work, 0) }
    let args = f.ast.b.d[p]
    for j in irange(0, list_len(f.ast, args)) {
        let a = list_at(f.ast, args, j)
        if rk(f.ast.rf.d[a]) == RK_FIELD() && rnum(f.ast.rf.d[a]) < nf {
            let q = pm_of(f, c, f.ast.a.d[a])
            c.work.d[from + rnum(f.ast.rf.d[a])] = q
        }
    }
    return pm_group(c, PK_CON(), number, from, t)
}

// The value of an integer or character constant in an order that is the same for signed and unsigned numbers
fn pm_int(mut f: Front, mut c: Check, x: int, t: int) -> int {
    let k = f.ast.k.d[x]
    mut v = f.ast.a.d[x]
    c.pm.known = true
    if k == N_UN() { v = 0 - f.ast.a.d[f.ast.b.d[x]] } else { if k != N_INT() && k != N_CHAR() { v = pm_const(f, c, x) } }
    if t == TY_U64() { return v ^ (1 << 63) }
    return v
}

// The number behind the name of a constant
fn pm_const(mut f: Front, mut c: Check, x: int) -> int {
    let mark = diags_mark(f)
    let base = c.out.n
    mut out = ints_new(2)
    ints_push(out, 0)
    ints_push(out, 0)
    let rf = f.ast.rf.d[x]
    if !const_int(f, x, c.d, c.module, out) { c.pm.known = false ; out.d[0] = 0 }
    f.ast.rf.d[x] = rf
    diags_drop(f, mark)
    c.out.n = base
    return out.d[0]
}

fn pm_literal(mut f: Front, mut c: Check, x: int, t: int) -> int {
    let k = f.ast.k.d[x]
    if k == N_NONE() { return pat_new(c.pm, PK_CON(), 0, 0, 0, t) }
    if k == N_BOOL() { return pat_new(c.pm, PK_CON(), f.ast.a.d[x], 0, 0, t) }
    if k == N_STR() {
        // Equal texts get equal numbers
        return pat_new(c.pm, PK_VALUE(), name_of(f.nm, f.src.lits.d, f.ast.a.d[x], f.ast.b.d[x]), 0, 0, t)
    }
    mut lit = x
    if k == N_UN() { lit = f.ast.b.d[x] }
    if f.ast.k.d[lit] == N_FLOAT() || is_float_ty(t) { return pat_new(c.pm, PK_VALUE(), f.ast.a.d[lit] ^ b2i(k == N_UN()), 0, 0, t) }
    if f.ast.k.d[lit] == N_INT() || f.ast.k.d[lit] == N_CHAR() {
        let v = pm_int(f, c, x, t)
        return pat_new(c.pm, PK_RANGE(), v, v, 0, t)
    }
    return pat_new(c.pm, PK_VALUE(), 0 - x, 0, 0, t)
}

fn int_low(t: int) -> int {
    if t == TY_CHAR() || (t >= TY_U8() && t <= TY_U32()) { return 0 }
    return (0 - 1) << (int_bits(t) - 1)
}

fn int_high(t: int) -> int {
    if t == TY_CHAR() { return 1114111 }
    if t >= TY_U8() && t <= TY_U32() { return (1 << int_bits(t)) - 1 }
    return int_low(t) ^ (0 - 1)
}

fn pm_range(mut f: Front, mut c: Check, p: int, t: int) -> int {
    if is_float_ty(t) { return pat_new(c.pm, PK_VALUE(), 0 - p, 0, 0, t) }
    let a = f.ast.a.d[p]
    let b = f.ast.b.d[p]
    mut lo = int_low(t)
    mut hi = int_high(t)
    mut known = true
    if a != 0 { lo = pm_int(f, c, a, t) ; known = c.pm.known }
    if b != 0 {
        hi = pm_int(f, c, b, t)
        if !c.pm.known { known = false }
        if f.ast.c.d[p] == 0 { hi = hi - 1 }
    }
    // A range that depends on something else covers nothing for sure
    if !known { return pat_new(c.pm, PK_VALUE(), 0 - p, 0, 0, t) }
    return pat_new(c.pm, PK_RANGE(), lo, hi, 0, t)
}

// ---- the search -----------------------------------------------------------------------------------------------
// A matrix has `rows` rows of w patterns from c.pm.rows.d[at] on; the last row is the question. Rows of w patterns that
// describe values matching the last row and no other are appended to wit, at most `limit` in all. Returns how many were added
fn pm_solve(mut f: Front, mut m: Pats, at: int, rows: int, w: int) -> int {
    m.steps -= rows
    if m.steps < 0 { return 0 }
    if w == 0 {
        if rows > 1 { return 0 }
        m.limit -= 1
        return 1
    }
    let q = at + (rows - 1) * w
    let h = m.rows.d[q]
    let k = m.k.d[h]
    if k == PK_OR() { return pm_split_or(f, m, at, rows, w, h) }
    // An alternative in the first column of another row becomes several rows
    for r in irange(0, rows - 1) {
        if m.k.d[m.rows.d[at + r * w]] == PK_OR() { return pm_expand(f, m, at, rows, w) }
    }
    if k == PK_CON() { return pm_take(f, m, at, rows, w, m.a.d[h], m.n.d[h], h) }
    if k == PK_VALUE() { return pm_value(f, m, at, rows, w, h) }
    if k == PK_RANGE() { return pm_ints(f, m, at, rows, w, m.a.d[h], m.b.d[h], m.ty.d[h]) }
    if k == PK_RUN() { return pm_lengths(f, m, at, rows, w, h) }
    return pm_blank(f, m, at, rows, w)
}

fn pm_split_or(mut f: Front, mut m: Pats, at: int, rows: int, w: int, h: int) -> int {
    let q = at + (rows - 1) * w
    mut found = 0
    for i in irange(0, m.n.d[h]) {
        if m.limit > 0 {
            m.rows.d[q] = m.args.d[m.b.d[h] + i]
            found += pm_solve(f, m, at, rows, w)
        }
    }
    m.rows.d[q] = h
    return found
}

fn pm_push_row(mut m: Pats, from: int, w: int) { for i in irange(0, w) { ints_push(m.rows, m.rows.d[from + i]) } }

fn pm_expand(mut f: Front, mut m: Pats, at: int, rows: int, w: int) -> int {
    let to = m.rows.n
    mut count = 0
    for r in irange(0, rows) {
        let from = at + r * w
        let h = m.rows.d[from]
        if m.k.d[h] == PK_OR() && r < rows - 1 {
            for i in irange(0, m.n.d[h]) {
                pm_push_row(m, from, w)
                m.rows.d[m.rows.n - w] = m.args.d[m.b.d[h] + i]
                count += 1
            }
        } else {
            pm_push_row(m, from, w)
            count += 1
        }
    }
    let found = pm_solve(f, m, to, count, w)
    m.rows.n = to
    return found
}

// The rows that fit constructor number c with n parts, without their first pattern but with its parts. h = 0: any value of it
fn pm_take(mut f: Front, mut m: Pats, at: int, rows: int, w: int, c: int, n: int, h: int) -> int {
    let to = m.rows.n
    mut count = 0
    mut ty = m.ty.d[h]
    for r in irange(0, rows) {
        let from = at + r * w
        let x = m.rows.d[from]
        let k = m.k.d[x]
        if k == PK_WILD() || (k == PK_CON() && m.a.d[x] == c) {
            for i in irange(0, n) { if k == PK_WILD() || i >= m.n.d[x] { ints_push(m.rows, 0) } else { ints_push(m.rows, m.args.d[m.b.d[x] + i]) } }
            for j in irange(1, w) { ints_push(m.rows, m.rows.d[from + j]) }
            count += 1
            if k == PK_CON() && ty == 0 { ty = m.ty.d[x] }
        }
    }
    let first = m.wit.n
    let found = pm_solve(f, m, to, count, n + w - 1)
    m.rows.n = to
    pm_wrap(m, first, found, w, PK_CON(), c, n, ty)
    return found
}

// `found` rows of n + w - 1 patterns become rows of w: the first n are the parts of one pattern
fn pm_wrap(mut m: Pats, first: int, found: int, w: int, k: int, a: int, n: int, ty: int) {
    if n == 0 { pm_front(m, first, found, w, pat_new(m, k, a, 0, 0, ty)) ; return }
    for r in irange(0, found) {
        let from = first + r * (n + w - 1)
        let to = first + r * w
        let b = m.args.n
        for i in irange(0, n) { ints_push(m.args, m.wit.d[from + i]) }
        m.wit.d[to] = pat_new(m, k, a, b, n, ty)
        for j in irange(1, w) { m.wit.d[to + j] = m.wit.d[from + n + j - 1] }
    }
    m.wit.n = first + found * w
}

// Rows that begin with a blank, without it. `head` stands in front of what is found
fn pm_default(mut f: Front, mut m: Pats, at: int, rows: int, w: int, head: int) -> int {
    let to = m.rows.n
    mut count = 0
    for r in irange(0, rows) {
        let from = at + r * w
        if m.k.d[m.rows.d[from]] == PK_WILD() || r == rows - 1 {
            for j in irange(1, w) { ints_push(m.rows, m.rows.d[from + j]) }
            count += 1
        }
    }
    let first = m.wit.n
    let found = pm_solve(f, m, to, count, w - 1)
    m.rows.n = to
    pm_front(m, first, found, w, head)
    return found
}

// `found` rows of w - 1 patterns get one more in front
fn pm_front(mut m: Pats, first: int, found: int, w: int, head: int) {
    for i in irange(0, found) { ints_push(m.wit, 0) }
    mut r = found - 1
    while r >= 0 {
        mut j = w - 2
        while j >= 0 {
            m.wit.d[first + r * w + 1 + j] = m.wit.d[first + r * (w - 1) + j]
            j -= 1
        }
        m.wit.d[first + r * w] = head
        r -= 1
    }
}

// The question has a text or a float in front
fn pm_value(mut f: Front, mut m: Pats, at: int, rows: int, w: int, h: int) -> int {
    let to = m.rows.n
    mut count = 0
    for r in irange(0, rows) {
        let from = at + r * w
        let x = m.rows.d[from]
        if m.k.d[x] == PK_WILD() || (m.k.d[x] == PK_VALUE() && m.a.d[x] == m.a.d[h]) {
            for j in irange(1, w) { ints_push(m.rows, m.rows.d[from + j]) }
            count += 1
        }
    }
    let first = m.wit.n
    let found = pm_solve(f, m, to, count, w - 1)
    m.rows.n = to
    pm_front(m, first, found, w, h)
    return found
}

// The question begins with a blank: every kind of value has to be looked at that some row treats in its own way
fn pm_blank(mut f: Front, mut m: Pats, at: int, rows: int, w: int) -> int {
    mut h = 0
    for r in irange(0, rows - 1) { if h == 0 { h = m.rows.d[at + r * w] } }
    let k = m.k.d[h]
    if h == 0 || k == PK_VALUE() { return pm_default(f, m, at, rows, w, 0) }
    let ty = m.ty.d[h]
    if k == PK_RANGE() { return pm_ints(f, m, at, rows, w, int_low(ty), int_high(ty), 0 - ty) }
    if k == PK_RUN() { return pm_lengths(f, m, at, rows, w, 0) }
    // Constructors
    let total = pm_count(f, ty)
    let from = m.seen.n
    for i in irange(0, total) { ints_push(m.seen, 0 - 1) }
    for s in irange(0, rows - 1) {
        let x = m.rows.d[at + s * w]
        if m.k.d[x] == PK_CON() && m.a.d[x] < total { m.seen.d[from + m.a.d[x]] = m.n.d[x] }
    }
    mut found = 0
    mut rest = 0 - 1
    for c in irange(0, total) {
        let n = m.seen.d[from + c]
        if m.limit > 0 {
            if n >= 0 { found += pm_take(f, m, at, rows, w, c, n, 0) } else {
                // All constructors nobody mentions behave alike
                if rest != 0 {
                    let args = pm_arity(f, ty, c)
                    let b = m.args.n
                    for j in irange(0, args) { ints_push(m.args, 0) }
                    rest = pm_default(f, m, at, rows, w, pat_new(m, PK_CON(), c, b, args, ty))
                    found += rest
                }
            }
        }
    }
    m.seen.n = from
    return found
}

// Number of constructors of a type
fn pm_count(f: Front, ty: int) -> int {
    if ty == TY_BOOL() { return 2 }
    if f.ty.kind.d[ty] == K_NOM() {
        let d = f.ty.a.d[ty]
        if f.de.kind.d[d] == D_ENUM() { return info(f, d, I_NFIELDS()) }
    }
    return 1
}

fn pm_arity(f: Front, ty: int, c: int) -> int {
    if f.ty.kind.d[ty] == K_TUPLE() { return tl_len(f.ty, f.ty.a.d[ty]) }
    if f.ty.kind.d[ty] != K_NOM() { return 0 }
    let d = f.ty.a.d[ty]
    if f.de.kind.d[d] == D_ENUM() { return variant_fields(f, d, c) }
    return info(f, d, I_NFIELDS())
}

// Integers from lo to hi: between two neighbouring borders of ranges all values behave alike
// type1 < 0: the question is a blank, not a range
fn pm_ints(mut f: Front, mut m: Pats, at: int, rows: int, w: int, lo: int, hi: int, type1: int) -> int {
    if lo > hi { return 0 }
    let exact = type1 > 0
    mut ty = type1
    if !exact { ty = 0 - type1 }
    let from = m.order.n
    ints_push(m.order, lo)
    for r in irange(0, rows - 1) {
        let x = m.rows.d[at + r * w]
        if m.k.d[x] == PK_RANGE() && m.a.d[x] <= m.b.d[x] {
            if m.a.d[x] > lo && m.a.d[x] <= hi { ints_push(m.order, m.a.d[x]) }
            if m.b.d[x] >= lo && m.b.d[x] < hi { ints_push(m.order, m.b.d[x] + 1) }
        }
    }
    sort_up(m, from)
    mut found = 0
    let n = m.order.n - from
    for i in irange(0, n) {
        let a = m.order.d[from + i]
        mut b = hi
        if i + 1 < n { b = m.order.d[from + i + 1] - 1 }
        if m.limit > 0 && (i == 0 || a != m.order.d[from + i - 1]) {
            mut head = 0
            if exact || n > 1 { head = pat_new(m, PK_RANGE(), a, b, 0, ty) }
            found += pm_between(f, m, at, rows, w, a, b, head)
        }
    }
    m.order.n = from
    return found
}

// Heap sort of order[from..]: a match on integers may have thousands of arms
fn sort_up(mut m: Pats, from: int) {
    let n = m.order.n - from
    mut i = n / 2 - 1
    while i >= 0 { sift(m, from, i, n) ; i -= 1 }
    mut e = n - 1
    while e > 0 {
        let x = m.order.d[from]
        m.order.d[from] = m.order.d[from + e]
        m.order.d[from + e] = x
        sift(m, from, 0, e)
        e -= 1
    }
}

fn sift(mut m: Pats, from: int, start: int, n: int) {
    mut i = start
    while true {
        mut big = i * 2 + 1
        if big >= n { return }
        if big + 1 < n { if m.order.d[from + big + 1] > m.order.d[from + big] { big += 1 } }
        if m.order.d[from + big] <= m.order.d[from + i] { return }
        let x = m.order.d[from + i]
        m.order.d[from + i] = m.order.d[from + big]
        m.order.d[from + big] = x
        i = big
    }
}

fn pm_between(mut f: Front, mut m: Pats, at: int, rows: int, w: int, a: int, b: int, head: int) -> int {
    let to = m.rows.n
    mut count = 0
    for r in irange(0, rows) {
        let from = at + r * w
        let x = m.rows.d[from]
        if m.k.d[x] == PK_WILD() || r == rows - 1 || (m.k.d[x] == PK_RANGE() && m.a.d[x] <= a && b <= m.b.d[x]) {
            for j in irange(1, w) { ints_push(m.rows, m.rows.d[from + j]) }
            count += 1
        }
    }
    let first = m.wit.n
    let found = pm_solve(f, m, to, count, w - 1)
    m.rows.n = to
    pm_front(m, first, found, w, head)
    return found
}

// Runs: each length up to the longest one a row speaks about, then all longer ones together. h = question or 0
fn pm_lengths(mut f: Front, mut m: Pats, at: int, rows: int, w: int, h: int) -> int {
    mut top = 0
    mut ty = m.ty.d[h]
    for r in irange(0, rows) {
        let x = m.rows.d[at + r * w]
        if m.k.d[x] == PK_RUN() {
            top = max2(top, m.n.d[x] + b2i(m.a.d[x] < 0))
            ty = m.ty.d[x]
        }
    }
    if top > 40 { return 0 }
    mut lo = 0
    mut hi = top
    if f.ty.kind.d[ty] == K_ARR() {
        // An array has one length
        let count = ty_head(f.ty, f.ty.b.d[ty])
        if f.ty.kind.d[count] == K_NUM() { if f.ty.a.d[count] <= 40 { lo = f.ty.a.d[count] ; hi = lo } }
    }
    mut found = 0
    for size in irange(lo, hi + 1) {
        if m.limit > 0 { found += pm_length(f, m, at, rows, w, size, size == top && lo != hi, ty) }
    }
    return found
}

fn pm_length(mut f: Front, mut m: Pats, at: int, rows: int, w: int, size: int, more: bool, ty: int) -> int {
    let to = m.rows.n
    mut count = 0
    for r in irange(0, rows) {
        let from = at + r * w
        let x = m.rows.d[from]
        let k = m.k.d[x]
        let front = m.a.d[x]
        let n = m.n.d[x]
        if k == PK_WILD() || (k == PK_RUN() && ((front < 0 && n == size && !more) || (front >= 0 && n <= size))) {
            for i in irange(0, size) {
                mut e = 0
                if k == PK_RUN() {
                    if front < 0 || i < front { e = m.args.d[m.b.d[x] + i] } else {
                        if i >= size - (n - front) { e = m.args.d[m.b.d[x] + i - (size - n)] }
                    }
                }
                ints_push(m.rows, e)
            }
            for j in irange(1, w) { ints_push(m.rows, m.rows.d[from + j]) }
            count += 1
        } else {
            if r == rows - 1 { m.rows.n = to ; return 0 }
        }
    }
    let first = m.wit.n
    let found = pm_solve(f, m, to, count, size + w - 1)
    m.rows.n = to
    mut mark = 0 - 1
    if more { mark = size }
    pm_wrap(m, first, found, w, PK_RUN(), mark, size, ty)
    return found
}

// ---- match ----------------------------------------------------------------------------------------------------------
// Is every value of type t caught by an arm of the match n, does every arm catch something?
fn check_arms(mut f: Front, mut c: Check, n: int, t: int) {
    let arms = f.ast.b.d[n]
    let count = list_len(f.ast, arms)
    if ty_head(f.ty, t) == TY_ERR() || t == TY_NEVER() { return }
    if arms_simple(f, c, n, t, arms, count) { return }
    c.pm.k.n = 1
    c.pm.a.n = 1
    c.pm.b.n = 1
    c.pm.n.n = 1
    c.pm.ty.n = 1
    c.pm.args.n = 0
    c.pm.rows.n = 0
    c.pm.steps = 100000
    mut rows = 0
    for i in irange(0, count) {
        let arm = list_at(f.ast, arms, i)
        let p = f.ast.a.d[arm]
        let x = pm_of(f, c, p)
        ints_push(c.pm.rows, x)
        c.pm.wit.n = 0
        c.pm.limit = 1
        if rows > 0 && pm_solve(f, c.pm, 0, rows + 1, 1) == 0 && c.pm.steps >= 0 { note_arm(f, c, p) }
        if f.ast.b.d[arm] != 0 { c.pm.rows.n -= 1 } else { rows += 1 }
    }
    // An arm that takes everything ends the question
    for j in irange(0, count) {
        let last = list_at(f.ast, arms, count - 1 - j)
        if f.ast.b.d[last] == 0 { if pat_sure(f, f.ast.a.d[last]) { return } }
    }
    ints_push(c.pm.rows, 0)
    c.pm.wit.n = 0
    c.pm.limit = 40
    c.pm.steps = 100000
    let found = pm_solve(f, c.pm, 0, rows + 1, 1)
    if c.pm.steps < 0 { msg_match_large(f, c, n) ; return }
    if found > 0 { msg_missing(f, c, n, t, found) }
}

// The usual case: an enum whose arms are names of variants with plain variables inside. One mark for each variant
fn arms_simple(mut f: Front, mut c: Check, n: int, t: int, arms: int, count: int) -> bool {
    let h = ty_head(f.ty, t)
    if f.ty.kind.d[h] != K_NOM() { return false }
    let d = f.ty.a.d[h]
    if f.de.kind.d[d] != D_ENUM() { return false }
    let total = info(f, d, I_NFIELDS())
    let from = c.pm.seen.n
    for i in irange(0, total) { ints_push(c.pm.seen, 0) }
    mut left = total
    mut good = true
    for j in irange(0, count) {
        let arm = list_at(f.ast, arms, j)
        let p = f.ast.a.d[arm]
        let r = f.ast.rf.d[p]
        let k = f.ast.k.d[p]
        if f.ast.b.d[arm] != 0 || left == 0 { good = false } else {
            if rk(r) == RK_VARIANT() && (k == P_BIND() || k == P_CTOR()) {
                if k == P_CTOR() { if !pat_fields_sure(f, c, f.ast.b.d[p]) { good = false } }
                if c.pm.seen.d[from + rnum(r)] != 0 { good = false } else { c.pm.seen.d[from + rnum(r)] = 1 ; left -= 1 }
            } else {
                if k == P_LIT() && f.ast.k.d[f.ast.a.d[p]] == N_NONE() && is_opt(f, h) && c.pm.seen.d[from] == 0 { c.pm.seen.d[from] = 1 ; left -= 1 } else {
                    if pat_sure(f, p) { left = 0 } else { good = false }
                }
            }
        }
    }
    c.pm.seen.n = from
    return good && left == 0
}

fn ck_is(mut f: Front, mut c: Check, n: int) -> int {
    let x = f.ast.a.d[n]
    let p = f.ast.b.d[n]
    let t = check_hint(f, c, x, 0)
    let mark = scope_in(c)
    let from = f.lo.name.n
    let sure = check_pattern(f, c, p, t, x)
    if f.lo.name.n > from { msg_is_names(f, c, n, from) } else { if sure { note_sure(f, c, p) } }
    scope_out(f, c, mark)
    return typed(f, c, n, TY_BOOL())
}
