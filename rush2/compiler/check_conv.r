// Conversions: may a value of one type stand where another one is wanted, and what happens to it on the way.
//
// Nothing is lost silently: narrow integers become int, unsigned ones wider unsigned ones, integers floats,
// f32 becomes f64. An int becomes narrower with a check. f64 to f32, float to integer, u64 to int are written.
// What constants become: check_const.r.

// Why a type is wanted: kind and one number
fn WHY_PARAM() -> int { return 1 }     // node D_PARAM
fn WHY_FIELD() -> int { return 2 }     // node D_FIELD
fn WHY_RESULT() -> int { return 3 }    // node of the type or 0
fn WHY_TYPE() -> int { return 4 }      // node of the type written at a variable
fn WHY_LOCAL() -> int { return 5 }     // the variable
fn WHY_OTHER() -> int { return 6 }     // node whose value has the type: other arm, other side, first element
fn WHY_COND() -> int { return 7 }
fn WHY_INDEX() -> int { return 8 }
fn WHY_PLACE() -> int { return 9 }     // node of the place that is changed
fn WHY_COUNT() -> int { return 10 }
fn WHY_CLAUSE() -> int { return 11 }   // clause of a contract
fn WHY_TEXT() -> int { return 12 }     // text after an assertion
fn WHY_LOGIC() -> int { return 13 }    // operand of && || !
fn WHY_LITERAL() -> int { return 14 }  // literal in a pattern: node of the value that is matched
fn WHY_ERROR() -> int { return 15 }    // error that leaves the function
fn WHY_DEFAULT() -> int { return 16 }  // default of a parameter or field: its node
fn WHY_OPERAND() -> int { return 17 }  // node of the operator
fn WHY_CLOSURE() -> int { return 18 }  // result of a closure: its node
fn WHY_KEY() -> int { return 19 }      // key of a map: node of the index
fn WHY_LANE() -> int { return 20 }
fn WHY_OLD() -> int { return 21 }      // ..old: node of the construction
fn WHY_FORMAT() -> int { return 22 }
fn WHY_BOUND() -> int { return 23 }    // in the list of waiting conversions: a bound of a type argument

// What `fit` answers besides the conversions
fn FIT_NO() -> int { return 0 - 1 }
fn FIT_DIV() -> int { return 0 - 3 }   // quotient of integers used as a float

fn cv_then(cv: int, next: int) -> int {
    if cv < 0 { return cv }
    if cv < 256 { if cv == 0 { return next } ; return cv + (next << 8) }
    if cv < 65536 { return cv + (next << 16) }
    return cv + (next << 24)
}

// The value of node n has type `have`, `want` is required. Returns the type it has afterwards
fn convert(mut f: Front, mut c: Check, n: int, have: int, want: int, wk: int, wa: int) -> int {
    if want == 0 || have == want { return have }
    let h = ty_head(f.ty, have)
    let w = ty_head(f.ty, want)
    if h == w || w == TY_ERR() { return h }
    if h == TY_ERR() { vars_error(f, w) ; return w }
    if (f.ty.kind.d[w] == K_FN() || f.ty.kind.d[w] == K_DFN()) && call_receiver(f.ty.kind.d[h]) {
        let callback = call_as_fn(f, c, n, h, w, wk, wa)
        if callback != 0 { return callback }
    }
    let r = fit(f, c, n, h, w)
    if r == 0 { return w }
    if r > 0 {
        cv_set(f, c, n, r, w)
        if f.ty.kind.d[h] == K_FN() { closure_stored(f, c, n) }
        return w
    }
    if r == FIT_DIV() { msg_quotient(f, c, n, w, wk, wa) } else { msg_mismatch(f, c, n, h, w, wk, wa) }
    // A failed conversion to a trait object cannot infer its remaining
    // type arguments. Keep the mismatch at the offending argument as
    // the diagnostic, just as when the argument itself had an error.
    if wk == WHY_PARAM() && f.ty.kind.d[w] == K_DYN() { vars_error(f, w) }
    return TY_ERR()
}

fn cv_set(mut f: Front, mut c: Check, n: int, cv: int, to: int) {
    let old = f.ast.cv.d[n]
    mut bytes = cv
    if old != 0 {
        // A second round, after an arm had been converted already
        bytes = old & 4294967295
        mut rest = cv
        while rest > 0 {
            bytes = cv_then(bytes, rest & 255)
            rest = rest >> 8
        }
    }
    f.ast.cv.d[n] = bytes + (to << 32)
    if (cv & 255) == CV_DYN() || ((cv >> 8) & 255) == CV_DYN() { ints_push(c.us.insts, n) }
    if (f.ty.flags.d[to] & TF_VAR()) != 0 { ints_push(c.late, n) }
}

// Conversions that turn h into w (both resolved at the top, different), or FIT_*
fn fit(mut f: Front, mut c: Check, n: int, h: int, w: int) -> int {
    if h == w { return 0 }
    if h <= TY_F64() && w <= TY_F64() { return fit_num(f, n, h, w) }
    if h == TY_NEVER() { return CV_NEVER() }
    let hk = f.ty.kind.d[h]
    let wk = f.ty.kind.d[w]
    if hk == K_VAR() || wk == K_VAR() { return fit_var(f, c, n, h, w, hk, wk) }
    // A place where a value is wanted: its value
    if hk == K_MUT() && wk != K_MUT() { return fit(f, c, n, ty_head(f.ty, f.ty.a.d[h]), w) }
    if wk == K_NOM() {
        let wd = f.ty.a.d[w]
        if wd == f.lang.d[LANG_OPTION()] { return fit_option(f, c, n, h, w) }
        if wd == f.lang.d[LANG_RESULT()] { return fit_result(f, c, n, h, w) }
        if wd == f.lang.d[LANG_JSON()] && wd != 0 && !is_json(f, h) { return json_from(f, c, n, h, w) }
        if wd == f.lang.d[LANG_STRING()] { if h == TY_STR() { return CV_GROW() } }
        if wd == f.lang.d[LANG_LIST()] && (hk == K_ARR() || hk == K_RUN() || hk == K_MRUN()) {
            if unify(f, f.ty.a.d[h], nom_arg(f, w, 0)) { return CV_GROW() }
            return FIT_NO()
        }
        if h == TY_NEVER() { return CV_NEVER() }
        if wd == f.lang.d[LANG_TENSOR()] && wd != 0 {
            if is_nom(f, h, wd) { return fit_tensor(f, h, w) }
            let item = elem_of(f, h)
            if item != 0 {
                if !unify(f, item, nom_arg(f, w, 0)) || !unify(f, dims_open(f.ty, 1), nom_arg(f, w, 1)) { return FIT_NO() }
                if hk == K_RUN() || hk == K_MRUN() { return CV_TENSOR() }
                return cv_then(CV_FREEZE(), CV_TENSOR())
            }
        }
        if unify(f, h, w) { return shape_conversion(f, h, w) }
        if is_nom(f, h, wd) && f.de.kind.d[wd] == D_STRUCT() { return fit_layer(f, h, w) }
        return fit_error(f, h, w)
    }
    if w == TY_STR() {
        if is_string(f, h) { return CV_FREEZE() }
        if h == TY_CHAR() { return CV_TEXT() }
        return FIT_NO()
    }
    if wk == K_RUN() || wk == K_MRUN() { return fit_run(f, h, w, hk, wk) }
    if wk == K_ARR() && hk != K_ARR() {
        // The number of elements is checked while the program runs
        let has = part_of_run(f, h)
        if has != 0 { if unify(f, has, f.ty.a.d[w]) { return CV_EXACT() } }
        return FIT_NO()
    }
    if wk == K_DYN() {
        if hk == K_DYN() { return fit_same(f, h, w) }
        if bound_ok(f, h, f.ty.a.d[w]) { return CV_DYN() }
        return FIT_NO()
    }
    if (wk == K_DFN() && hk == K_FN()) || (wk == K_FN() && hk == K_DFN()) {
        let same = ty_make(f.ty, wk, f.ty.a.d[h], f.ty.b.d[h])
        if unify(f, same, w) { return CV_DYN() }
        return FIT_NO()
    }
    return fit_same(f, h, w)
}

// Two tensors: `_` takes every size; a size that only the run time knows is compared where the type names one
fn fit_tensor(mut f: Front, h: int, w: int) -> int {
    if !unify(f, nom_arg(f, h, 0), nom_arg(f, w, 0)) { return FIT_NO() }
    return fit_dimensions(f, nom_arg(f, h, 1), nom_arg(f, w, 1))
}

fn fit_dimensions(mut f: Front, a: int, b: int) -> int {
    if a == b { return 0 }
    if f.ty.kind.d[a] == K_BLANK() && f.ty.kind.d[b] == K_PAR() { if ty_head(f.ty, f.ty.a.d[a]) == b { return CV_SHAPE() } }
    if f.ty.kind.d[a] != K_DIMS() || f.ty.kind.d[b] != K_DIMS() { return fit_same(f, a, b) }
    let la = f.ty.a.d[a]
    let lb = f.ty.a.d[b]
    if tl_len(f.ty, la) != tl_len(f.ty, lb) { return FIT_NO() }
    mut cv = 0
    for i in irange(0, tl_len(f.ty, la)) {
        let x = ty_head(f.ty, tl_at(f.ty, la, i))
        let y = ty_head(f.ty, tl_at(f.ty, lb, i))
        if x != y {
            if f.ty.kind.d[x] == K_VAR() || f.ty.kind.d[y] == K_VAR() { if !unify(f, x, y) { return FIT_NO() } } else {
                if !size_open(f, y) { if size_open(f, x) { cv = CV_SHAPE() } else { return FIT_NO() } }
            }
        }
    }
    return cv
}
fn size_open(f: Front, x: int) -> bool { return f.ty.kind.d[x] == K_NUM() && f.ty.a.d[x] < 0 }

// A layer can hide an axis behind a numeric parameter, as in
// Linear<in, out>. Give it the same wildcard rules as Mat<in, out>,
// but only for dimensions. Array lengths and ordinary types must unify.
fn fit_layer(mut f: Front, h: int, w: int) -> int {
    let pars = info(f, f.ty.a.d[w], I_GENS())
    let count = tl_len(f.ty, pars)
    if count == 0 || count != tl_len(f.ty, f.ty.b.d[h]) || count != tl_len(f.ty, f.ty.b.d[w]) { return FIT_NO() }
    let mark = trail_open(f)
    mut cv = 0
    for i in irange(0, count) {
        let x = ty_head(f.ty, nom_arg(f, h, i))
        let y = ty_head(f.ty, nom_arg(f, w, i))
        if x == y { continue }
        let p = tl_at(f.ty, pars, i)
        // The entire shape can also be one parameter. Shape<s> in the
        // value supplies the same runtime comparisons as in a Tensor.
        if f.ty.kind.d[p] == K_PAR() && f.ty.b.d[p] == PK_NUM() && par_uses(f, p) == PU_SHAPE() && f.ty.kind.d[x] == K_DIMS() && f.ty.kind.d[y] == K_DIMS() {
            let how = fit_dimensions(f, x, y)
            if how < 0 { trail_close(f, mark, false) ; return FIT_NO() }
            if how == CV_SHAPE() { cv = how }
            continue
        }
        if f.ty.kind.d[p] == K_PAR() && f.ty.b.d[p] == PK_NUM() && par_uses(f, p) == PU_DIM() {
            if size_open(f, x) && f.ty.kind.d[y] == K_PAR() { cv = CV_SHAPE() ; continue }
            if size_open(f, y) && f.ty.kind.d[x] == K_PAR() { continue }
        }
        if !same_all(f, x, y) { trail_close(f, mark, false) ; return FIT_NO() }
        if shape_conversion(f, x, y) != 0 { cv = CV_SHAPE() }
    }
    trail_close(f, mark, true)
    return cv
}

// Unification accepts a runtime dimension in place of a number. Keep
// the obligation even when a layer or a collection wraps the tensor.
fn shape_conversion(mut f: Front, have: int, want: int) -> int {
    let h = ty_head(f.ty, have)
    let w = ty_head(f.ty, want)
    if h == w { return 0 }
    let k = f.ty.kind.d[h]
    if k == K_BLANK() && (f.ty.kind.d[w] == K_DIMS() || f.ty.kind.d[w] == K_PAR()) { return CV_SHAPE() }
    if k != f.ty.kind.d[w] { return 0 }
    if k == K_NUM() && size_open(f, h) && !size_open(f, w) { return CV_SHAPE() }
    if k == K_ARR() || k == K_RUN() || k == K_MRUN() { return shape_conversion(f, f.ty.a.d[h], f.ty.a.d[w]) }
    if k != K_DIMS() && k != K_TUPLE() && k != K_NOM() { return 0 }
    if k == K_NOM() && f.ty.a.d[h] != f.ty.a.d[w] { return 0 }
    let a = if k == K_NOM() { f.ty.b.d[h] } else { f.ty.a.d[h] }
    let b = if k == K_NOM() { f.ty.b.d[w] } else { f.ty.a.d[w] }
    if a == b || tl_len(f.ty, a) != tl_len(f.ty, b) { return 0 }
    for i in irange(0, tl_len(f.ty, a)) {
        if shape_conversion(f, tl_at(f.ty, a, i), tl_at(f.ty, b, i)) != 0 { return CV_SHAPE() }
    }
    return 0
}

fn fit_same(mut f: Front, h: int, w: int) -> int {
    if unify(f, h, w) { return shape_conversion(f, h, w) }
    return FIT_NO()
}

// An error that becomes a wider error: Error takes every one, the others need an impl of From
fn fit_error(mut f: Front, h: int, w: int) -> int {
    if is_nom(f, w, f.lang.d[LANG_ERROR()]) && h != TY_UNIT() { return CV_ERROR() }
    return FIT_NO()
}

// What a value consists of that can be seen as a run: elements, or the bytes of a text; 0 = it cannot
fn part_of_run(f: Front, h: int) -> int {
    if h == TY_STR() || is_string(f, h) { return TY_U8() }
    return elem_of(f, h)
}

// Rows seen as runs, texts that grow seen as texts: a list of lists where a run of runs is wanted
fn rows_fit(mut f: Front, h: int, w: int) -> bool {
    let a = ty_head(f.ty, h)
    let b = ty_head(f.ty, w)
    if b == TY_STR() { return is_string(f, a) }
    if f.ty.kind.d[b] != K_RUN() { return false }
    let e = elem_of(f, a)
    if e == 0 { return false }
    return unify(f, e, f.ty.a.d[b]) || rows_fit(f, e, f.ty.a.d[b])
}

fn fit_run(mut f: Front, h: int, w: int, hk: int, wk: int) -> int {
    if is_nom(f, h, f.lang.d[LANG_TENSOR()]) && wk == K_RUN() {
        if !unify(f, nom_arg(f, h, 1), dims_open(f.ty, 1)) || !unify(f, nom_arg(f, h, 0), f.ty.a.d[w]) { return FIT_NO() }
        return CV_ITEMS()
    }
    let elem = part_of_run(f, h)
    if elem == 0 { return FIT_NO() }
    if wk == K_MRUN() && hk != K_MRUN() { return FIT_NO() }
    if !unify(f, elem, f.ty.a.d[w]) {
        if wk == K_RUN() && elem_of(f, h) != 0 { if rows_fit(f, elem, f.ty.a.d[w]) { return CV_ROWS() } }
        return FIT_NO()
    }
    if hk == wk { return shape_conversion(f, h, w) }
    return CV_FREEZE()
}

fn fit_option(mut f: Front, mut c: Check, n: int, h: int, w: int) -> int {
    let inner = nom_arg(f, w, 0)
    if is_opt(f, h) {
        let from = nom_arg(f, h, 0)
        if unify(f, from, inner) { return shape_conversion(f, h, w) }
        // String? as str?, List<T>? as [T]?: the same words without the capacity
        if fit(f, c, n, from, inner) == CV_FREEZE() { return CV_FREEZE() }
        return FIT_NO()
    }
    return cv_then(fit(f, c, n, h, inner), CV_SOME())
}

fn fit_result(mut f: Front, mut c: Check, n: int, h: int, w: int) -> int {
    let inner = nom_arg(f, w, 0)
    if is_res(f, h) {
        if !unify(f, nom_arg(f, h, 0), inner) { return FIT_NO() }
        let e1 = nom_arg(f, h, 1)
        let e2 = nom_arg(f, w, 1)
        if unify(f, e1, e2) { return shape_conversion(f, h, w) }
        if error_way(f, c, e1, e2) != 0 { return CV_ERROR() }
        return FIT_NO()
    }
    return cv_then(fit(f, c, n, h, inner), CV_OK())
}

// How an error of type e1 becomes one of type e2: a declaration (function `from`), 1 = built in, 0 = not at all
fn error_way(mut f: Front, mut c: Check, e1: int, e2: int) -> int {
    let i = from_find(f, e1, e2, c.us.got)
    if i != 0 { use_decl(f, c, i, 0) ; return i }
    if is_nom(f, e2, f.lang.d[LANG_ERROR()]) { return 1 }
    return 0
}

// ---- numbers ---------------------------------------------------------------------------------
// A literal, perhaps with a sign or as the only content of a block: its type is still free
fn const_expr(f: Front, n: int) -> bool {
    let k = f.ast.k.d[n]
    if k == N_INT() || k == N_FLOAT() { return true }
    if k == N_NAME() || k == N_FIELD() {
        // const LIMIT = 300 without a type is as free as the number
        let r = f.ast.rf.d[n]
        return rk(r) == RK_DECL() && has_flag(f, rnum(r), DF_NUMBER())
    }
    if k == N_UN() && f.ast.a.d[n] == OP_NEG() {
        let k2 = f.ast.k.d[f.ast.b.d[n]]
        return k2 == N_INT() || k2 == N_FLOAT()
    }
    if k == N_BLOCK() && f.ast.a.d[n] == 0 && f.ast.b.d[n] != 0 {
        let k3 = f.ast.k.d[f.ast.b.d[n]]
        if k3 == N_INT() || k3 == N_FLOAT() || k3 == N_UN() { return const_expr(f, f.ast.b.d[n]) }
    }
    return false
}

// Does every value of integer type h fit into w?
fn int_holds(w: int, h: int) -> bool {
    if w == h { return true }
    let bh = int_bits(h)
    let bw = int_bits(w)
    if is_signed_ty(w) {
        if is_signed_ty(h) { return bh <= bw }
        return bh < bw
    }
    return !is_signed_ty(h) && bh <= bw
}

fn fit_num(f: Front, n: int, h: int, w: int) -> int {
    if h == TY_NEVER() { return CV_NEVER() }
    if is_int_ty(h) {
        if is_int_ty(w) {
            if int_holds(w, h) { return CV_WIDEN() }
            if h == TY_INT() && w != TY_U64() { return CV_NARROW() }
            return FIT_NO()
        }
        if is_float_ty(w) {
            if has_quotient(f, n) { return FIT_DIV() }
            return CV_TOFLOAT()
        }
        return FIT_NO()
    }
    if is_float_ty(h) && is_float_ty(w) {
        if w == TY_F64() || (w == TY_F32() && h != TY_F64()) { return CV_FWIDEN() }
        return FIT_NO()
    }
    if h == TY_CHAR() && (w == TY_INT() || w == TY_U32() || w == TY_U64()) { return CV_WIDEN() }
    return FIT_NO()
}

// A quotient of two integers, perhaps multiplied or added to, that is about to become a float
fn has_quotient(f: Front, n: int) -> bool {
    mut x = n
    for i in irange(0, 64) {
        if f.ast.k.d[x] == N_UN() || (f.ast.k.d[x] == N_BLOCK() && f.ast.a.d[x] == 0 && f.ast.b.d[x] != 0) { x = f.ast.b.d[x] } else {
            if f.ast.k.d[x] != N_BIN() || f.ast.rf.d[x] != 0 { return false }
            let op = f.ast.a.d[x]
            if op == OP_DIV() { return true }
            if op != OP_MUL() && op != OP_ADD() && op != OP_SUB() { return false }
            x = f.ast.b.d[x]
        }
    }
    return false
}

fn var_bind(mut f: Front, v: int, ty: int) {
    if v == ty { return }
    // a list of unknown numbers is no unknown itself: its parts are
    if f.ty.kind.d[v] != K_VAR() { unify(f, v, ty) ; return }
    f.ty.vto.d[f.ty.a.d[v]] = ty
}

// At least one of the two is unknown
fn fit_var(mut f: Front, mut c: Check, n: int, h: int, w: int, hk: int, wk: int) -> int {
    let hc = var_class(f, h)
    let wc = var_class(f, w)
    if hc == VC_ANY() && wk != K_VAR() {
        let to = default_of(f, h)
        if to != 0 { if is_list(f, ty_head(f.ty, to)) { return fit_gather(f, c, n, h, w, to) } }
    }
    if hc == VC_ANY() || wc == VC_ANY() { return fit_same(f, h, w) }
    if wk == K_PAR() && hc > VC_ANY() { if unify(f, h, w) { return 0 } }
    if hc == VC_INT() { return fit_int_var(f, c, n, h, w, wc) }
    if hc == VC_FLOAT() {
        if wc == VC_FLOAT() || wc == VC_INT() { var_bind(f, w, h) ; return 0 }
        if is_float_ty(w) { var_bind(f, h, w) ; return 0 }
        return fit_wrap(f, c, n, h, w)
    }
    // Something known goes to a number whose type is unknown
    if wc == VC_INT() {
        if is_float_ty(h) || h == TY_INT() || h == TY_U64() { var_bind(f, w, h) ; return 0 }
        if is_int_ty(h) { var_bind(f, w, TY_INT()) ; return CV_WIDEN() }
        return FIT_NO()
    }
    if h == TY_F32() || h == TY_F64() { var_bind(f, w, h) ; return 0 }
    if h == TY_F16() || h == TY_BF16() { var_bind(f, w, TY_F32()) ; return CV_FWIDEN() }
    if is_int_ty(h) {
        if has_quotient(f, n) { return FIT_DIV() }
        return CV_TOFLOAT()
    }
    return FIT_NO()
}

// What the unknown h becomes when nobody asks for something else, 0 = there is no such type
fn default_of(f: Front, h: int) -> int {
    mut i = f.ix.defs.n - 2
    while i >= 0 {
        if ty_head(f.ty, f.ix.defs.d[i]) == h { return f.ix.defs.d[i + 1] }
        i -= 2
    }
    return 0
}

// The container that collect() makes is still open; `list` is the one it makes without a wish. Where a run or a text is wanted it
// makes the list or text that is seen as one; where an option is wanted, usually what is inside of it
fn fit_gather(mut f: Front, mut c: Check, n: int, h: int, w: int, list: int) -> int {
    let k = f.ty.kind.d[w]
    if k == K_RUN() || k == K_ARR() {
        let made = nom1(f, LANG_LIST(), f.ty.a.d[w])
        var_bind(f, h, made)
        return fit(f, c, n, made, w)
    }
    if w == TY_STR() && f.lang.d[LANG_STRING()] != 0 {
        var_bind(f, h, ty_make(f.ty, K_NOM(), f.lang.d[LANG_STRING()], 0))
        return CV_FREEZE()
    }
    if is_opt(f, w) || is_res(f, w) {
        let item = tl_one(f.ty, nom_arg(f, ty_head(f.ty, list), 0))
        f.ix.at = f.ast.at.d[n]
        if !bound_ok(f, w, ty_make(f.ty, K_TRAIT(), f.lang.d[LANG_GATHER()], item)) { return fit_wrap(f, c, n, h, w) }
    }
    return fit_same(f, h, w)
}

// h is the open type of integer constants, or of a value made of them
fn fit_int_var(mut f: Front, mut c: Check, n: int, h: int, w: int, wc: int) -> int {
    if wc == VC_INT() { var_bind(f, h, w) ; return 0 }
    if is_int_ty(w) {
        if w == TY_U64() || w == TY_INT() || const_expr(f, n) || all_const(f, n) { var_bind(f, h, w) ; return 0 }
        var_bind(f, h, TY_INT())
        return CV_NARROW()
    }
    if is_float_ty(w) || wc == VC_FLOAT() {
        // Numbers alone are done in the wanted type, but what 1 / 2 means there has to be written; the rest is an integer first
        if has_quotient(f, n) { var_bind(f, h, TY_INT()) ; return FIT_DIV() }
        if floats_too(f, n) { var_bind(f, h, w) ; return 0 }
        var_bind(f, h, TY_INT())
        return CV_TOFLOAT()
    }
    return fit_wrap(f, c, n, h, w)
}

// Constants inside T? and T ! E
fn fit_wrap(mut f: Front, mut c: Check, n: int, h: int, w: int) -> int {
    if is_json(f, w) { return json_from(f, c, n, h, w) }
    if is_opt(f, w) { return cv_then(fit(f, c, n, h, nom_arg(f, w, 0)), CV_SOME()) }
    if is_res(f, w) { return cv_then(fit(f, c, n, h, nom_arg(f, w, 0)), CV_OK()) }
    return FIT_NO()
}

// ---- one type for several values --------------------------------------------------------------
// The type that holds the values of both types without a loss, 0 = there is none
fn common_type(mut f: Front, x: int, y: int) -> int {
    let a = ty_head(f.ty, x)
    let b = ty_head(f.ty, y)
    if a == b || b == TY_NEVER() || a == TY_ERR() { return a }
    if a == TY_NEVER() || b == TY_ERR() { return b }
    let ca = var_class(f, a)
    let cb = var_class(f, b)
    if ca == VC_ANY() || cb == VC_ANY() {
        if unify(f, a, b) { return ty_head(f.ty, a) }
        return 0
    }
    if ca >= 0 && cb >= 0 {
        if ca == VC_FLOAT() { var_bind(f, b, a) ; return a }
        var_bind(f, a, b)
        return b
    }
    if ca >= 0 { return common_var(f, a, b, ca) }
    if cb >= 0 { return common_var(f, b, a, cb) }
    if a <= TY_F64() && b <= TY_F64() { return common_num(a, b) }
    return common_other(f, a, b)
}

fn common_var(mut f: Front, v: int, t: int, class: int) -> int {
    if f.ty.kind.d[t] == K_PAR() { if unify(f, v, t) { return t } ; return 0 }
    if is_float_ty(t) {
        if class == VC_FLOAT() { var_bind(f, v, max2(t, TY_F32())) }
        if t < TY_F32() { return TY_F32() }
        return t
    }
    if class == VC_INT() && is_int_ty(t) {
        if t == TY_U64() { return t }
        return TY_INT()
    }
    if is_opt(f, t) {
        let inner = common_type(f, v, nom_arg(f, t, 0))
        if inner == 0 { return 0 }
        return nom1(f, LANG_OPTION(), inner)
    }
    if is_res(f, t) {
        let good = common_type(f, v, nom_arg(f, t, 0))
        if good == 0 { return 0 }
        return nom2(f, LANG_RESULT(), good, nom_arg(f, t, 1))
    }
    return 0
}

fn common_num(a: int, b: int) -> int {
    if is_int_ty(a) && is_int_ty(b) {
        if int_holds(a, b) { return a }
        if int_holds(b, a) { return b }
        if a != TY_U64() && b != TY_U64() { return TY_INT() }
        return 0
    }
    if is_float_ty(a) && is_float_ty(b) {
        if a == TY_F64() || b == TY_F64() { return TY_F64() }
        return TY_F32()
    }
    if is_float_ty(a) && is_int_ty(b) { return a }
    if is_int_ty(a) && is_float_ty(b) { return b }
    return 0
}

fn common_other(mut f: Front, a: int, b: int) -> int {
    if is_opt(f, a) && !is_opt(f, b) { return common_wrap(f, b, a) }
    if is_opt(f, b) && !is_opt(f, a) { return common_wrap(f, a, b) }
    if is_res(f, a) && !is_res(f, b) { return common_wrap(f, b, a) }
    if is_res(f, b) && !is_res(f, a) { return common_wrap(f, a, b) }
    if is_text(f, a) && is_text(f, b) { return TY_STR() }
    let ea = elem_of(f, a)
    let eb = elem_of(f, b)
    if ea != 0 && eb != 0 && a != b {
        if !unify(f, ea, eb) { return 0 }
        if unify(f, a, b) { return a }
        return ty_run(f.ty, ty_head(f.ty, ea))
    }
    if unify(f, a, b) { return a }
    return 0
}

// t is T? or T ! E, x something else that may be the T
fn common_wrap(mut f: Front, x: int, t: int) -> int {
    let inner = common_type(f, x, nom_arg(f, t, 0))
    if inner == 0 { return 0 }
    if is_opt(f, t) { return nom1(f, LANG_OPTION(), inner) }
    return nom2(f, LANG_RESULT(), inner, nom_arg(f, t, 1))
}

// Type of the elements of a run, an array or a list, 0 for everything else
fn elem_of(f: Front, ty: int) -> int {
    let t = ty_head(f.ty, ty)
    let k = f.ty.kind.d[t]
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() { return ty_head(f.ty, f.ty.a.d[t]) }
    if is_list(f, t) { return nom_arg(f, t, 0) }
    return 0
}

// ---- the end of a body ---------------------------------------------------------------------------
// Conversions and bounds that waited for a type: those whose types are known by now, or all of them
fn waits_run(mut f: Front, mut c: Check, first: int, last: bool) {
    let count = c.wait.n
    mut keep = first
    mut i = first
    while i < count {
        let n = c.wait.d[i]
        let h = c.wait.d[i + 1]
        let w = c.wait.d[i + 2]
        let wk = c.wait.d[i + 3]
        let wa = c.wait.d[i + 4]
        i += 5
        mut open = kind_of(f, h) == K_VAR()
        if wk != WHY_BOUND() && kind_of(f, w) == K_VAR() { open = true }
        if open && !last {
            c.wait.d[keep] = n
            c.wait.d[keep + 1] = h
            c.wait.d[keep + 2] = w
            c.wait.d[keep + 3] = wk
            c.wait.d[keep + 4] = wa
            keep += 5
        } else {
            if wk == WHY_BOUND() { bound_test(f, c, n, h, w) } else { convert(f, c, n, h, w, wk, wa) }
        }
    }
    // What was added meanwhile moves up
    while i < c.wait.n {
        c.wait.d[keep] = c.wait.d[i]
        keep += 1
        i += 1
    }
    c.wait.n = keep
}

// Unknowns with a default; the block of an `attempt` without a value gives () only when nothing else is known
fn defaults_run(mut f: Front, mut c: Check, last: bool) {
    mut i = c.us.defs0
    while i < f.ix.defs.n {
        let v = ty_head(f.ty, f.ix.defs.d[i])
        let t = f.ix.defs.d[i + 1]
        if f.ty.kind.d[v] == K_VAR() && (t == TY_UNIT()) == last {
            if t != TY_UNIT() || var_class(f, v) == VC_ANY() { unify(f, v, t) }
        }
        i += 2
    }
}

fn finish_types(mut f: Front, mut c: Check) {
    waits_run(f, c, 0, false)
    defaults_run(f, c, false)
    waits_run(f, c, 0, false)
    defaults_run(f, c, true)
    f.ix.defs.n = c.us.defs0
    waits_run(f, c, 0, false)
    bounds_choose(f, c, 0)
    // Constants that nothing decided
    for v2 in irange(c.var0, f.ty.vto.n) {
        if f.ty.vto.d[v2] == 0 {
            if f.ty.vclass.d[v2] == VC_INT() { f.ty.vto.d[v2] = TY_INT() }
            if f.ty.vclass.d[v2] == VC_FLOAT() { f.ty.vto.d[v2] = TY_F64() }
        }
    }
    waits_run(f, c, 0, true)
    c.wait.n = 0
    starts_sure(f, c)
    maps_empty(f, c)
    for u in irange(c.var0, f.ty.vto.n) {
        if f.ty.vto.d[u] == 0 {
            msg_unknown(f, c, u)
            f.ty.vto.d[u] = 0 - 1
        }
    }
    finish_nodes(f, c)
}

// `for x in chain` calls each, next or len and at of the chain; runs, lists and ranges are loops of the machine
fn walk_calls(mut f: Front, mut c: Check, n: int, item: int) {
    let s = f.ast.b.d[n]
    mut t = ty_full(f.ty, seen_type(f, s))
    if f.ty.kind.d[t] == K_MUT() { t = f.ty.a.d[t] }
    if elem_of(f, t) != 0 || t == TY_ERR() || rk(f.ast.rf.d[n]) != RK_DECL() || is_nom(f, t, f.lang.d[LANG_RANGE()]) { return }
    let td = rnum(f.ast.rf.d[n])
    let xt = tl_two(f.ty, t, item)
    if (list_flags(f.ty, xt) & TF_ERR()) != 0 { return }
    let at = f.ast.at.d[s]
    let each = member_find(f, td, c.nm.d[CN_EACH()])
    if each != 0 { need_call(f, each, xt, at) ; return }
    let next = member_find(f, td, c.nm.d[CN_NEXT()])
    if next != 0 { need_call(f, next, xt, at) ; return }
    let len1 = member_find(f, td, NM_LEN())
    let at1 = member_find(f, td, c.nm.d[CN_AT()])
    if len1 != 0 { need_call(f, len1, xt, at) }
    if at1 != 0 { need_call(f, at1, xt, at) }
}

// A value that becomes `dyn Trait` brings all functions of the trait and of its parents along
fn dyn_calls(mut f: Front, n: int) {
    let cv = f.ast.cv.d[n]
    if (cv & 255) != CV_DYN() && ((cv >> 8) & 255) != CV_DYN() { return }
    mut to = ty_full(f.ty, cv >> 32)
    mut steps = 0
    while f.ty.kind.d[to] == K_NOM() && steps < 4 && f.ty.b.d[to] != 0 { to = tl_at(f.ty, f.ty.b.d[to], 0) ; steps += 1 }
    if f.ty.kind.d[to] != K_DYN() { return }
    mut t = ty_full(f.ty, f.ast.ty.d[n])
    if f.ty.kind.d[t] == K_MUT() { t = f.ty.a.d[t] }
    let first = f.ix.stk.n
    ints_push(f.ix.stk, f.ty.a.d[to])
    parents_all(f, first, t)
    let last = f.ix.stk.n
    for k in irange(first, last) {
        let tr = f.ix.stk.d[k]
        let base = f.ix.stk.n
        ints_push(f.ix.stk, t)
        for i in irange(0, tl_len(f.ty, f.ty.b.d[tr])) { ints_push(f.ix.stk, tl_at(f.ty, f.ty.b.d[tr], i)) }
        let xt = stk_list(f, base)
        let list = info(f, f.ty.a.d[tr], I_MEMBERS())
        for j in irange(0, pool_len(f, list)) {
            let g = pool_at(f, list, j)
            if f.de.kind.d[g] == D_FN() && (list_flags(f.ty, xt) & TF_ERR()) == 0 { sig(f, g) ; if info(f, g, I_GENS()) == 0 { need_call(f, g, xt, f.ast.at.d[n]) } }
        }
    }
    f.ix.stk.n = first
}

fn finish_nodes(mut f: Front, mut c: Check) {
    for j in irange(0, c.late.n) {
        let n = c.late.d[j]
        f.ast.ty.d[n] = ty_full(f.ty, f.ast.ty.d[n])
        let cv = f.ast.cv.d[n]
        if cv != 0 { f.ast.cv.d[n] = (cv & 4294967295) + (ty_full(f.ty, cv >> 32) << 32) }
    }
    c.late.n = 0
    for x in irange(c.lo0, f.lo.ty.n) { f.lo.ty.d[x] = ty_full(f.ty, f.lo.ty.d[x]) }
    for k in irange(0, c.us.insts.n) {
        let m = c.us.insts.d[k]
        // A closure that is stored is here for its conversion; its `xt` is a list of variables
        if f.ast.k.d[m] == N_CLOSURE() { continue }
        let xt = tl_full(f.ty, f.ast.xt.d[m])
        f.ast.xt.d[m] = xt
        if f.ast.k.d[m] == N_FOR() { if xt != 0 { walk_calls(f, c, m, tl_at(f.ty, xt, 0)) } } else {
            if xt != 0 && (list_flags(f.ty, xt) & TF_ERR()) == 0 { need_call(f, rnum(f.ast.rf.d[m]), xt, f.ast.at.d[m]) }
        }
        if f.ast.cv.d[m] != 0 { dyn_calls(f, m) }
    }
    c.us.insts.n = 0
    mut h = 0
    while h < c.us.hid.n {
        let ht = tl_full(f.ty, c.us.hid.d[h + 1])
        if ht != 0 && (list_flags(f.ty, ht) & TF_ERR()) == 0 { need_call(f, c.us.hid.d[h], ht, c.us.hid.d[h + 2]) }
        h += 3
    }
    c.us.hid.n = 0
    finish_consts(f, c)
}
