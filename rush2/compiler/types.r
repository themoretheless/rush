// Types. Equal types have equal numbers, so comparing two resolved types is comparing two integers.
// A type is a kind and two numbers; lists of types are interned as well (list 0 = empty).

struct Types { kind: Ints, a: Ints, b: Ints, flags: Ints, slots: i64_buf,
               pool: Ints, lslots: i64_buf, lists: Ints,
               vto: Ints, vclass: Ints, vat: Ints,
               work: Ints,
               seen: Ints, done: Ints, stamp: int,           // results of the running call of ty_full or ty_subst: a type is rebuilt once per call
               k1: int, k2: int, k3: int,                    // keys of the hash
               args_d: int, res_d: int,                      // declarations of Args<F> and of F.Result
               istr: Ints, ires: Ints, ipar: Ints }          // by function that is a type (decl_item.r): structure of its parameters, 0 = it has none; type of its result; its generic parameters

// Fixed numbers of the built-in types
fn TY_ERR() -> int { return 0 }       // unknown because of an error that was reported
fn TY_UNIT() -> int { return 1 }
fn TY_NEVER() -> int { return 2 }
fn TY_BOOL() -> int { return 3 }
fn TY_CHAR() -> int { return 4 }
fn TY_I8() -> int { return 5 }
fn TY_I16() -> int { return 6 }
fn TY_I32() -> int { return 7 }
fn TY_INT() -> int { return 8 }
fn TY_U8() -> int { return 9 }
fn TY_U16() -> int { return 10 }
fn TY_U32() -> int { return 11 }
fn TY_U64() -> int { return 12 }
fn TY_F16() -> int { return 13 }
fn TY_BF16() -> int { return 14 }
fn TY_F32() -> int { return 15 }
fn TY_F64() -> int { return 16 }
fn TY_STR() -> int { return 17 }
fn TY_REGION() -> int { return 18 }   // address of a region record, only in trusted modules
fn TY_LAST_FIXED() -> int { return 18 }

// Kinds; a fixed type has kind K_FIXED and a = its own number
fn K_FIXED() -> int { return 0 }
fn K_RUN() -> int { return 1 }        // [T]: a = element
fn K_MRUN() -> int { return 2 }       // mut [T]
fn K_ARR() -> int { return 3 }        // [T; N]: a = element, b = type of kind K_NUM or K_PAR
fn K_TUPLE() -> int { return 4 }      // a = list, at least two items
fn K_FN() -> int { return 5 }         // fn(A, B) -> R: a = list of parameters, b = result. The code is known while compiling
fn K_DFN() -> int { return 6 }        // dyn fn(A, B) -> R
fn K_DYN() -> int { return 7 }        // dyn Trait: a = type of kind K_TRAIT
fn K_NOM() -> int { return 8 }        // structure or enum: a = declaration, b = list of arguments
fn K_PAR() -> int { return 9 }        // generic parameter: a = number of the parameter in Prog, b = 1 for an integer
fn K_NUM() -> int { return 10 }       // integer in a type: a = value
fn K_VAR() -> int { return 11 }       // unknown yet: a = number of the variable
fn K_PTR() -> int { return 12 }       // Ptr<T>, only in trusted modules
fn K_SIMD() -> int { return 13 }      // simd<T, N>: a = element, b as in K_ARR
fn K_DIMS() -> int { return 14 }      // [m, n] as an argument: a = list of K_NUM, K_PAR, K_VAR
fn K_TRAIT() -> int { return 15 }     // trait with arguments: a = declaration, b = list
fn K_MUT() -> int { return 16 }       // mut T as the parameter of a function type
fn K_META() -> int { return 17 }      // the type itself as a value (T in T.new()): a
fn K_RANK() -> int { return 18 }      // number of dimensions of a: Shape<s> is [int; K_RANK(s)]. Where a is a K_DIMS it is a K_NUM
fn K_ITEM() -> int { return 20 }      // the function with a name a, for the types b of its generic parameters: what F is in call<F>(f: F) (decl_item.r)
fn K_BLANK() -> int { return 19 }     // [_; s]: as many dimensions as a has, their sizes are known only at run time. Where a is a K_DIMS it is one itself

fn TF_VAR() -> int { return 1 }       // contains an unknown
fn TF_PAR() -> int { return 2 }       // contains a generic parameter
fn TF_ERR() -> int { return 4 }
fn TF_DIMS() -> int { return 8 }      // contains a list of dimensions

fn types_new() -> Types { return types_keyed(1) }
fn types_keyed(seed: int) -> Types {
    let k = key_of(seed)
    mut t = Types { kind: ints_new(1024), a: ints_new(1024), b: ints_new(1024), flags: ints_new(1024), slots: i64_buf(4096),
                    pool: ints_new(1024), lslots: i64_buf(1024), lists: ints_new(256),
                    vto: ints_new(256), vclass: ints_new(256), vat: ints_new(256), work: ints_new(64),
                    seen: ints_new(1024), done: ints_new(1024), stamp: 0,
                    k1: k, k2: m31(k * 16807), k3: m31(k * 48271),
                    args_d: 0, res_d: 0, istr: ints_new(8), ires: ints_new(8), ipar: ints_new(8) }
    ints_push(t.pool, 0)
    ints_push(t.lists, 0)
    for i in irange(0, TY_LAST_FIXED() + 1) {
        ints_push(t.kind, 0)
        ints_push(t.a, i)
        ints_push(t.b, 0)
        ints_push(t.flags, 0)
    }
    t.flags.d[0] = TF_ERR()
    return t
}

fn ty_hash(t: Types, kind: int, a: int, b: int) -> int {
    let low = m31((a & 2147483647) * t.k1)
    let high = m31((((a >> 31) & 2147483647) ^ (kind << 20)) * t.k2)
    return m31(low + high + m31((b & 2147483647) * t.k3))
}

fn types_grow(mut t: Types) {
    let n = len(t.slots) * 2
    mut fresh = i64_buf(n)
    if len(fresh) < n { no_memory() }
    mut i = TY_LAST_FIXED() + 1
    while i < t.kind.n {
        mut p = ty_hash(t, t.kind.d[i], t.a.d[i], t.b.d[i]) & (n - 1)
        while fresh[p] != 0 { p = (p + 1) & (n - 1) }
        fresh[p] = i
        i += 1
    }
    t.slots = fresh
}

// Args<F> and F.Result of a function that is known are types of their own: the structure of its parameters, its result. 0 = no such type
fn ty_of_item(mut t: Types, a: int, b: int) -> int {
    if a == 0 || (a != t.args_d && a != t.res_d) || tl_len(t, b) != 1 { return 0 }
    let x = ty_head(t, tl_at(t, b, 0))
    if t.kind.d[x] != K_ITEM() { return 0 }
    let d = t.a.d[x]
    let xt = t.b.d[x]
    if a == t.args_d { return if t.istr.d[d] == 0 { 0 } else { ty_make(t, K_NOM(), t.istr.d[d], xt) } }
    let r = ty_subst(t, t.ires.d[d], t.ipar.d[d], xt)
    // Whoever is in the middle of replacing something else may not take these results for its own
    t.stamp += 1
    return r
}

// The type with this kind and content
fn ty_make(mut t: Types, kind: int, a: int, b: int) -> int {
    if kind == K_NOM() {
        let real1 = ty_of_item(t, a, b)
        if real1 != 0 { return real1 }
    }
    if t.kind.n * 2 >= len(t.slots) { types_grow(t) }
    let mask = len(t.slots) - 1
    mut p = ty_hash(t, kind, a, b) & mask
    while t.slots[p] != 0 {
        let i = t.slots[p]
        if t.kind.d[i] == kind && t.a.d[i] == a && t.b.d[i] == b { return i }
        p = (p + 1) & mask
    }
    let id = ints_push(t.kind, kind)
    ints_push(t.a, a)
    ints_push(t.b, b)
    ints_push(t.flags, ty_flags(t, kind, a, b))
    t.slots[p] = id
    return id
}

fn ty_flags(t: Types, kind: int, a: int, b: int) -> int {
    if kind == K_VAR() { return TF_VAR() }
    if kind == K_PAR() { return TF_PAR() }
    if kind == K_NUM() { return 0 }
    if kind == K_TUPLE() { return list_flags(t, a) }
    if kind == K_DIMS() { return bor(list_flags(t, a), TF_DIMS()) }
    if kind == K_BLANK() { return bor(t.flags.d[a], TF_DIMS()) }
    if kind == K_FN() || kind == K_DFN() { return bor(list_flags(t, a), t.flags.d[b]) }
    if kind == K_NOM() || kind == K_TRAIT() || kind == K_ITEM() { return list_flags(t, b) }
    if kind == K_ARR() || kind == K_SIMD() { return bor(t.flags.d[a], t.flags.d[b]) }
    return t.flags.d[a]
}

fn list_flags(t: Types, list: int) -> int {
    mut f = 0
    for i in irange(0, tl_len(t, list)) { f = bor(f, t.flags.d[tl_at(t, list, i)]) }
    return f
}

// ---- lists of types ------------------------------------------------------------------
fn tl_len(t: Types, list: int) -> int { return t.pool.d[list] }
fn tl_at(t: Types, list: int, i: int) -> int { return t.pool.d[list + 1 + i] }

fn tl_same(t: Types, list: int, work: Ints, from: int) -> bool {
    let n = work.n - from
    if t.pool.d[list] != n { return false }
    for i in irange(0, n) { if t.pool.d[list + 1 + i] != work.d[from + i] { return false } }
    return true
}

fn tl_hash(t: Types, work: Ints, from: int) -> int {
    mut h = work.n - from + 1
    mut i = from
    while i < work.n {
        h = m31(h * t.k1 + (work.d[i] & 2147483647) + 1)
        i += 1
    }
    return h
}

// The list of the types work[from..], which are taken off
fn tl_of(mut t: Types, mut work: Ints, from: int) -> int {
    if work.n == from { return 0 }
    if t.lists.n * 2 >= len(t.lslots) { lists_grow(t) }
    let mask = len(t.lslots) - 1
    mut p = tl_hash(t, work, from) & mask
    while t.lslots[p] != 0 {
        if tl_same(t, t.lslots[p], work, from) {
            work.n = from
            return t.lslots[p]
        }
        p = (p + 1) & mask
    }
    let at = ints_push(t.pool, work.n - from)
    mut i = from
    while i < work.n {
        ints_push(t.pool, work.d[i])
        i += 1
    }
    work.n = from
    ints_push(t.lists, at)
    t.lslots[p] = at
    return at
}

fn lists_grow(mut t: Types) {
    let n = len(t.lslots) * 2
    mut fresh = i64_buf(n)
    if len(fresh) < n { no_memory() }
    mut w = ints_new(16)
    mut i = 1
    while i < t.lists.n {
        let at = t.lists.d[i]
        w.n = 0
        for j in irange(0, t.pool.d[at]) { ints_push(w, t.pool.d[at + 1 + j]) }
        mut p = tl_hash(t, w, 0) & (n - 1)
        while fresh[p] != 0 { p = (p + 1) & (n - 1) }
        fresh[p] = at
        i += 1
    }
    t.lslots = fresh
}

fn tl_one(mut t: Types, x: int) -> int {
    mut w = ints_new(2)
    ints_push(w, x)
    return tl_of(t, w, 0)
}

fn tl_two(mut t: Types, x: int, y: int) -> int {
    mut w = ints_new(2)
    ints_push(w, x)
    ints_push(w, y)
    return tl_of(t, w, 0)
}

fn ty_run(mut t: Types, elem: int) -> int { return ty_make(t, K_RUN(), elem, 0) }
fn ty_num(mut t: Types, value: int) -> int { return ty_make(t, K_NUM(), value, 0) }

// ty_make for every kind: what K_RANK and K_BLANK say about a known list of dimensions is computed
fn ty_shaped(mut t: Types, kind: int, a: int, b: int) -> int {
    if kind != K_RANK() && kind != K_BLANK() { return ty_make(t, kind, a, b) }
    let s = ty_head(t, a)
    if s == TY_ERR() { return s }
    if t.kind.d[s] == K_BLANK() { return ty_shaped(t, kind, t.a.d[s], b) }
    if t.kind.d[s] != K_DIMS() { return ty_make(t, kind, s, b) }
    if kind == K_RANK() { return ty_num(t, tl_len(t, t.a.d[s])) }
    return dims_open(t, tl_len(t, t.a.d[s]))
}

// n dimensions that are known only at run time: [_, _]
fn dims_open(mut t: Types, n: int) -> int {
    mut w = ints_new(4)
    for i in irange(0, n) { ints_push(w, ty_num(t, 0 - 1)) }
    return ty_make(t, K_DIMS(), tl_of(t, w, 0), 0)
}

// ---- unknown types ---------------------------------------------------------------------
fn VC_ANY() -> int { return 0 }
fn VC_INT() -> int { return 1 }       // an integer constant: int unless something else is wanted
fn VC_FLOAT() -> int { return 2 }     // a float constant: f64 unless something else is wanted

fn ty_var(mut t: Types, class: int, at: int) -> int {
    let v = ints_push(t.vto, 0)
    ints_push(t.vclass, class)
    ints_push(t.vat, at)
    return ty_make(t, K_VAR(), v, 0)
}

// What is known about the outermost part of a type
fn ty_head(t: Types, ty: int) -> int {
    mut x = ty
    while t.kind.d[x] == K_VAR() {
        let to = t.vto.d[t.a.d[x]]
        // Below 0: a mistake was reported here, the type counts as TY_ERR
        if to <= 0 { if to < 0 { return 0 } ; return x }
        x = to
    }
    return x
}
fn var_error(mut t: Types, ty: int) { if t.kind.d[ty] == K_VAR() { t.vto.d[t.a.d[ty]] = 0 - 1 } }

fn is_int_ty(ty: int) -> bool { return ty >= TY_I8() && ty <= TY_U64() }
fn is_signed_ty(ty: int) -> bool { return ty >= TY_I8() && ty <= TY_INT() }
fn is_float_ty(ty: int) -> bool { return ty >= TY_F16() && ty <= TY_F64() }
fn int_bits(ty: int) -> int {
    if ty == TY_I8() || ty == TY_U8() { return 8 }
    if ty == TY_I16() || ty == TY_U16() { return 16 }
    if ty == TY_I32() || ty == TY_U32() { return 32 }
    return 64
}

// Both functions below visit each different type once per call: `let b = (a, a)` repeated forty times has forty types and 2^40 leaves
fn ty_seen(t: Types, x: int) -> bool { return x < t.seen.n && t.seen.d[x] == t.stamp }
fn ty_keep(mut t: Types, x: int, result: int) -> int {
    while t.seen.n <= x {
        ints_push(t.seen, 0)
        ints_push(t.done, 0)
    }
    t.seen.d[x] = t.stamp
    t.done.d[x] = result
    return result
}

// A type with every known unknown replaced
fn ty_full(mut t: Types, ty: int) -> int {
    let x = ty_head(t, ty)
    if (t.flags.d[x] & TF_VAR()) == 0 || t.kind.d[x] == K_VAR() { return x }
    t.stamp += 1
    return full_in(t, x)
}

fn tl_full(mut t: Types, list: int) -> int {
    t.stamp += 1
    return full_list(t, list)
}

fn full_in(mut t: Types, ty: int) -> int {
    let x = ty_head(t, ty)
    if (t.flags.d[x] & TF_VAR()) == 0 { return x }
    let k = t.kind.d[x]
    if k == K_VAR() { return x }
    if ty_seen(t, x) { return t.done.d[x] }
    let a = t.a.d[x]
    let b = t.b.d[x]
    if k == K_TUPLE() || k == K_DIMS() { return ty_keep(t, x, ty_make(t, k, full_list(t, a), b)) }
    if k == K_FN() || k == K_DFN() { return ty_keep(t, x, ty_make(t, k, full_list(t, a), full_in(t, b))) }
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() { return ty_keep(t, x, ty_make(t, k, a, full_list(t, b))) }
    if k == K_ARR() || k == K_SIMD() { return ty_keep(t, x, ty_make(t, k, full_in(t, a), full_in(t, b))) }
    return ty_keep(t, x, ty_shaped(t, k, full_in(t, a), b))
}

fn full_list(mut t: Types, list: int) -> int {
    if (list_flags(t, list) & TF_VAR()) == 0 { return list }
    mut w = ints_new(8)
    for i in irange(0, tl_len(t, list)) { ints_push(w, full_in(t, tl_at(t, list, i))) }
    return tl_of(t, w, 0)
}

// A type with generic parameters replaced: pars and args are lists of equal length, pars of kind K_PAR
fn ty_subst(mut t: Types, ty: int, pars: int, args: int) -> int {
    let x = ty_head(t, ty)
    if (t.flags.d[x] & 3) == 0 || pars == 0 { return x }
    t.stamp += 1
    return subst_in(t, x, pars, args)
}

fn tl_subst(mut t: Types, list: int, pars: int, args: int) -> int {
    t.stamp += 1
    return subst_list(t, list, pars, args)
}

fn subst_in(mut t: Types, ty: int, pars: int, args: int) -> int {
    let x = ty_head(t, ty)
    if (t.flags.d[x] & 3) == 0 || pars == 0 { return x }
    let k = t.kind.d[x]
    if k == K_VAR() { return x }
    if k == K_PAR() {
        for i in irange(0, tl_len(t, pars)) { if tl_at(t, pars, i) == x { return tl_at(t, args, i) } }
        return x
    }
    if ty_seen(t, x) { return t.done.d[x] }
    let a = t.a.d[x]
    let b = t.b.d[x]
    if k == K_TUPLE() || k == K_DIMS() { return ty_keep(t, x, ty_make(t, k, subst_list(t, a, pars, args), b)) }
    if k == K_FN() || k == K_DFN() { return ty_keep(t, x, ty_make(t, k, subst_list(t, a, pars, args), subst_in(t, b, pars, args))) }
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() { return ty_keep(t, x, ty_make(t, k, a, subst_list(t, b, pars, args))) }
    if k == K_ARR() || k == K_SIMD() { return ty_keep(t, x, ty_make(t, k, subst_in(t, a, pars, args), subst_in(t, b, pars, args))) }
    return ty_keep(t, x, ty_shaped(t, k, subst_in(t, a, pars, args), b))
}

fn subst_list(mut t: Types, list: int, pars: int, args: int) -> int {
    if list == 0 { return 0 }
    mut w = ints_new(8)
    for i in irange(0, tl_len(t, list)) { ints_push(w, subst_in(t, tl_at(t, list, i), pars, args)) }
    return tl_of(t, w, 0)
}
