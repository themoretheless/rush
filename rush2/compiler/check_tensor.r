// Tensors in index notation (spec 6.4), and the words of contracts: old, forall, exists.
//
// let c[i, j] = sum[k](a[i, k] * b[k, j]): the index names are variables of kind LK_INDEX. Their ranges come from the tensors they
// stand in: index_extent notes the dimension where a name is used alone. An N_ARG of such a list gets the variable in rf, the type of the
// dimension (K_NUM, K_PAR; -1 = known only at run time) in ty, and in d and xt the N_INDEX and the position in it that gave the range; d = 0: written.

fn indices_open(mut f: Front, mut c: Check, list: int, node: int, whole: bool) {
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        let span = f.ast.a.d[a]
        let name = f.ast.b.d[a]
        mut dim = 0
        if span != 0 {
            dim = ty_num(f.ty, 0 - 1)
            if f.ast.k.d[span] == N_RANGE() && f.ast.a.d[span] != 0 && f.ast.b.d[span] != 0 {
                for_range(f, c, span)
                let low = f.ast.a.d[span]
                let zero = f.ast.k.d[low] == N_INT() && f.ast.a.d[low] == 0
                if zero && f.ast.c.d[span] == 0 { let size = length_known(f, c, f.ast.b.d[span]) ; if size != 0 { dim = size } }
                if whole && !zero {
                    let d = err_at(f, 334, low)
                    say(f, "the elements of a tensor are numbered from 0 on")
                    fix_node(f, d, low, 0)
                    say(f, "0")
                }
            } else {
                check_hint(f, c, span, 0)
                let e = err_at(f, 334, span)
                say(f, "an index runs through a range")
                fix_node(f, e, span, 0)
                say(f, "0..?n")
            }
        }
        if name != 0 { index_name(f, c, a, name, node) }
        let v = local_new(f, c, name, a, TY_INT(), 0, LK_INDEX())
        c.us.copyof.d[v - c.lo0] = dim
        local_show(f, c, v)
        f.ast.rf.d[a] = ref_make(RK_LOCAL(), v)
        f.ast.d.d[a] = 0
    }
}

// The name of an index is a new one: in `for i … { let row[i] = … }` nobody could say which i is meant. n = definition or reduction
fn index_name(mut f: Front, mut c: Check, a: int, name: int, n: int) {
    let v = c.vis.d[name]
    if v == 0 { return }
    if f.lo.kind.d[v] == LK_ERROR() { return }
    let d = err(f, 202, f.ast.at.d[a], f.ast.at.d[a] + f.nm.size.d[name])
    tell_name(f, name)
    say(f, " is a variable already; an index needs a name of its own")
    why_node(f, d, f.lo.node.d[v])
    say(f, "declared here")
    // The whole definition with another name; one element of the variable may have been meant, so this is only offered
    let x = fix_node(f, d, n, 0)
    say_renamed(f, f.ast.at.d[n], f.ast.to.d[n], name)
    fix_title(f, x)
    say(f, "another name for the index")
}

// The text from at to `to` in which the name stands with a 2 behind it, except behind a dot
fn say_renamed(mut f: Front, at: int, to: int, name: int) {
    let s = f.nm.start.d[name]
    let size = f.nm.size.d[name]
    mut p = at
    while p < to {
        let ch = f.src.text.d[p]
        if !is_word_char(ch) { put(f.dg.text, ch) ; p += 1 } else {
            mut e = p
            while e < to && is_word_char(f.src.text.d[e]) { e += 1 }
            mut same = e - p == size && !(p > 0 && f.src.text.d[p - 1] == 46)
            for i in irange(0, size) { if same { same = f.src.text.d[p + i] == f.nm.text.d[s + i] } }
            put_slice(f.dg.text, f.src.text.d, p, e - p)
            if same { put(f.dg.text, 50) }
            p = e
        }
    }
}

fn is_word_char(x: int) -> bool { return (x >= 48 && x <= 57) || (x >= 65 && x <= 90) || (x >= 97 && x <= 122) || x == 95 || x >= 128 }

// Index x at position i of the N_INDEX n looks into a dimension of type dim: its range, when x is an index name
fn index_extent(mut f: Front, mut c: Check, n: int, x: int, dim: int, i: int) {
    if f.ast.k.d[x] != N_NAME() { return }
    let r = f.ast.rf.d[x]
    if rk(r) != RK_LOCAL() { return }
    let v = rnum(r)
    if f.lo.kind.d[v] != LK_INDEX() || v < c.lo0 { return }
    let q = v - c.lo0
    let have = c.us.copyof.d[q]
    let arg = f.lo.node.d[v]
    let open = f.ty.kind.d[ty_head(f.ty, dim)] == K_NUM() && f.ty.a.d[ty_head(f.ty, dim)] < 0
    if have == 0 {
        c.us.copyof.d[q] = dim
        f.ast.d.d[arg] = n
        f.ast.xt.d[arg] = i
        return
    }
    // A written range stands; whether the index stays inside of the dimension is asked for each element
    if f.ast.a.d[arg] != 0 { return }
    let h = ty_head(f.ty, have)
    if open || h == ty_head(f.ty, dim) { return }
    if f.ty.kind.d[h] == K_NUM() && f.ty.a.d[h] < 0 {
        // A dimension with a name is better than one that is known at run time only
        if f.ast.a.d[arg] == 0 { c.us.copyof.d[q] = dim ; f.ast.d.d[arg] = n ; f.ast.xt.d[arg] = i }
        return
    }
    if unify(f, h, dim) { return }
    let d = err_at(f, 334, x)
    say(f, "the index ")
    tell_name(f, f.lo.name.d[v])
    say(f, " has two ranges: `0..")
    say_ty(f, dim)
    say(f, "` here and `0..")
    say_ty(f, h)
    say(f, "`")
    if f.ast.d.d[arg] != 0 { why_node(f, d, f.ast.d.d[arg]) ; say(f, "the other range comes from here") } else { why_node(f, d, arg) ; say(f, "the other range is written here") }
    fix_node(f, d, x, 0)
    say(f, "?index")
}

// The dimensions of the indices of `list` go to f.ix.stk
fn indices_close(mut f: Front, mut c: Check, list: int) {
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        let v = rnum(f.ast.rf.d[a])
        mut dim = c.us.copyof.d[v - c.lo0]
        if dim == 0 {
            dim = TY_ERR()
            if f.ast.b.d[a] != 0 {
                let d = err_at(f, 334, a)
                say(f, "nothing tells the range of ")
                tell_name(f, f.ast.b.d[a])
                why_node(f, d, a)
                say(f, "it comes from a tensor that is indexed by the name alone, or is written")
                fix_behind(f, d, a, 0)
                say(f, " in 0..?n")
            }
        }
        typed(f, c, a, dim)
        ints_push(f.ix.stk, dim)
    }
}

fn st_tensor(mut f: Front, mut c: Check, n: int) {
    let list = f.ast.b.d[n]
    let rec = f.ast.d.d[n]
    if loop_rec(f.ast, rec, L_PAR()) != 0 { par_args(f, c, loop_rec(f.ast, rec, L_ARGS())) }
    let mark = scope_in(c)
    indices_open(f, c, list, n, true)
    let x = f.ast.c.d[n]
    let t = ty_head(f.ty, check_hint(f, c, x, 0))
    let base = f.ix.stk.n
    indices_close(f, c, list)
    scope_out(f, c, mark)
    let dims = ty_make(f.ty, K_DIMS(), stk_list(f, base), 0)
    if !(is_number(f, t) || t == TY_BOOL() || t == TY_ERR() || t == TY_NEVER() || f.ty.kind.d[t] == K_PAR()) {
        let d = err_at(f, 335, x)
        f.dg.got.d[d] = t
        say(f, "the elements of a tensor are numbers or `bool`, this is ")
        tell_a(f, t)
        fix_node(f, d, x, 0)
        say(f, "?number")
    }
    mut ty = TY_ERR()
    if f.lang.d[LANG_TENSOR()] != 0 && t != TY_ERR() { ty = nom2(f, LANG_TENSOR(), t, dims) }
    let v = local_new(f, c, f.ast.a.d[n], n, ty, 0, LK_VAR())
    local_show(f, c, v)
    f.ast.rf.d[n] = ref_make(RK_LOCAL(), v)
    f.ast.ty.d[n] = TY_UNIT()
}

// sum[k](a[i, k] * b[k, j])
fn ck_reduce(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let name = f.ast.a.d[n]
    let truth = name == NM_ANY() || name == NM_ALL() || name == NM_COUNT()
    let place1 = name == NM_ARGMIN() || name == NM_ARGMAX()
    let known = truth || place1 || (name >= NM_SUM() && name <= NM_MEAN()) || name == NM_LOGSUMEXP() || name == NM_SOFTMAX()
    if !known || c.vis.d[name] != 0 { return reduce_call(f, c, n, name, want) }
    let list = f.ast.b.d[n]
    if name == NM_SOFTMAX() { return ck_softmax(f, c, n, list, want) }
    let mark = scope_in(c)
    indices_open(f, c, list, n, false)
    let x = f.ast.c.d[n]
    mut t = TY_BOOL()
    if truth { check_to(f, c, x, TY_BOOL(), WHY_LOGIC(), n) } else {
        mut hint = want
        if place1 { hint = 0 }
        t = ty_head(f.ty, check_hint(f, c, x, hint))
    }
    let base = f.ix.stk.n
    indices_close(f, c, list)
    f.ix.stk.n = base
    scope_out(f, c, mark)
    if name == NM_COUNT() { return typed(f, c, n, TY_INT()) }
    if t == TY_ERR() || t == TY_NEVER() || truth { return typed(f, c, n, t) }
    if !is_number(f, t) && f.ty.kind.d[t] != K_PAR() { return reduce_numbers(f, c, n, x, name, t) }
    if place1 {
        // The position of the element: one number for each index
        let count = list_len(f.ast, list)
        if count == 1 { return typed(f, c, n, TY_INT()) }
        for i in irange(0, count) { ints_push(f.ix.stk, TY_INT()) }
        return typed(f, c, n, ty_make(f.ty, K_TUPLE(), stk_list(f, base), 0))
    }
    // Sums are computed like + : in int, u64, f32 or f64
    if name == NM_SUM() || name == NM_PRODUCT() || name == NM_MEAN() || name == NM_LOGSUMEXP() {
        if is_int_ty(t) && t != TY_INT() && t != TY_U64() { convert(f, c, x, t, TY_INT(), WHY_OPERAND(), n) ; t = TY_INT() }
        if t == TY_F16() || t == TY_BF16() { convert(f, c, x, t, TY_F32(), WHY_OPERAND(), n) ; t = TY_F32() }
        if (name == NM_MEAN() || name == NM_LOGSUMEXP()) && (is_int_ty(t) || var_class(f, t) == VC_INT()) { convert(f, c, x, t, TY_F64(), WHY_OPERAND(), n) ; t = TY_F64() }
    }
    return typed(f, c, n, t)
}

fn reduce_numbers(mut f: Front, mut c: Check, n: int, x: int, name: int, t: int) -> int {
    let d = err_at(f, 335, x)
    f.dg.got.d[d] = t
    tell_name(f, name)
    say(f, " needs numbers, this is ")
    tell_a(f, t)
    fix_node(f, d, x, 0)
    say(f, "?number")
    return typed(f, c, n, TY_ERR())
}

// let w[i, j] = softmax[j](m[i, j]): one value for each j, so j is an index of the definition around it
fn ck_softmax(mut f: Front, mut c: Check, n: int, list: int, want: int) -> int {
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        let name = f.ast.b.d[a]
        let v = c.vis.d[name]
        mut good = v >= c.lo0 && v != 0
        if good { good = f.lo.kind.d[v] == LK_INDEX() }
        if good { f.ast.rf.d[a] = ref_make(RK_LOCAL(), v) ; f.ast.d.d[a] = 0 ; f.ast.ty.d[a] = TY_INT() } else {
            let d = err_at(f, 334, a)
            say(f, "softmax gives one value for each ")
            tell_name(f, name)
            say(f, ", so ")
            tell_name(f, name)
            say(f, " also stands on the left")
            why_node(f, d, n)
            say(f, "`let w[i, j] = softmax[j](m[i, j])`; of a run it is `softmax(xs)`")
            let v2 = local_new(f, c, name, a, TY_ERR(), 1, LK_ERROR())
            local_show(f, c, v2)
        }
    }
    let x = f.ast.c.d[n]
    let t = ty_head(f.ty, check_hint(f, c, x, want))
    if t == TY_ERR() || t == TY_NEVER() { return typed(f, c, n, t) }
    if !is_float_ty(t) && var_class(f, t) != VC_FLOAT() && f.ty.kind.d[t] != K_PAR() { return reduce_numbers(f, c, n, x, f.ast.a.d[n], t) }
    if t == TY_F16() || t == TY_BF16() { convert(f, c, x, t, TY_F32(), WHY_OPERAND(), n) ; return typed(f, c, n, TY_F32()) }
    return typed(f, c, n, t)
}

// handlers[i](x): an index and a call that look like a reduction
fn reduce_call(mut f: Front, mut c: Check, n: int, name: int, want: int) -> int {
    let list = f.ast.b.d[n]
    let at = f.ast.at.d[n]
    let base = c.work.n
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        if f.ast.a.d[a] != 0 {
            c.work.n = base
            let d = err(f, 201, at, at + f.nm.size.d[name])
            tell_name(f, name)
            say(f, " is no reduction")
            why(f, d, at)
            say(f, "reductions over an index: sum product min max mean argmin argmax count any all logsumexp softmax")
            fix(f, d, at, at + f.nm.size.d[name], 0)
            say(f, "sum")
            return typed(f, c, n, TY_ERR())
        }
        ints_push(c.work, node3(f.ast, N_NAME(), f.ast.at.d[a], f.ast.to.d[a], f.ast.b.d[a], 0, 0))
    }
    let idx = list_of(f.ast, c.work, base)
    let x = f.ast.c.d[n]
    let g = node3(f.ast, N_NAME(), at, at + f.nm.size.d[name], name, 0, 0)
    mut to = f.ast.at.d[x]
    while to > at && f.src.text.d[to - 1] != 93 { to -= 1 }
    let e = node3(f.ast, N_INDEX(), at, to, g, idx, 0)
    let arg = node3(f.ast, N_ARG(), f.ast.at.d[x], f.ast.to.d[x], x, 0, 0)
    f.ast.k.d[n] = N_CALL()
    f.ast.a.d[n] = e
    ints_set(f.ast.b, n, list_one(f.ast, arg))
    f.ast.c.d[n] = 0
    return ck_call(f, c, n, want)
}

// ---- words of contracts -----------------------------------------------------------------------------------------------------
// old(e): the value of e where the function begins. Only parameters have one. b = 1: it stands in an invariant of a loop or in an assert (olds_allow)
fn ck_old(mut f: Front, mut c: Check, n: int, want: int) -> int {
    if c.contract != CT_POST() && f.ast.b.d[n] == 0 {
        let d = err_at(f, 602, n)
        say(f, "`old` is the value at the beginning of the function; it exists only in `ensures`, in `assert` and in the `invariant` of a loop")
        fix_node(f, d, n, 0)
        say_node(f, f.ast.a.d[n])
        return typed(f, c, n, check_hint(f, c, f.ast.a.d[n], want))
    }
    check_hint(f, c, f.ast.a.d[n], want)
    old_names(f, c, f.ast.a.d[n])
    return typed(f, c, n, seen_type(f, f.ast.a.d[n]))
}
fn old_names(mut f: Front, mut c: Check, n: int) {
    let rf = f.ast.rf.d[n]
    if f.ast.k.d[n] == N_NAME() && rk(rf) == RK_LOCAL() {
        let v = rnum(rf)
        if (f.lo.kind.d[v] != LK_PARAM() || f.lo.own.d[v] < 0) && f.lo.kind.d[v] != LK_ERROR() {
            let d = err_at(f, 602, n)
            say(f, "`")
            say_name(f, f.lo.name.d[v])
            say(f, "` does not exist where the function begins; `old` takes parameters only, so an index stands behind it: old(xs)[i]")
        }
        return
    }
    let from = f.ix.stk.n
    kids(f.ast, f.ix.stk, n)
    let to = f.ix.stk.n
    for i in irange(from, to) { old_names(f, c, f.ix.stk.d[i]) }
    f.ix.stk.n = from
}

// The condition n belongs to an assert or a loop: `old` may stand there
fn olds_allow(mut f: Front, n: int) {
    let base = f.ix.stk.n
    ints_push(f.ix.stk, n)
    while f.ix.stk.n > base {
        f.ix.stk.n -= 1
        let x = f.ix.stk.d[f.ix.stk.n]
        if f.ast.k.d[x] == N_OLD() { f.ast.b.d[x] = 1 }
        kids(f.ast, f.ix.stk, x)
    }
}

// A loop over anything but a range: its names have values only inside of a round, an invariant speaks about the place between two rounds
fn inv_names(mut f: Front, n: int, from: int, to: int) {
    let base = f.ix.stk.n
    ints_push(f.ix.stk, n)
    while f.ix.stk.n > base {
        f.ix.stk.n -= 1
        let x = f.ix.stk.d[f.ix.stk.n]
        let rf = f.ast.rf.d[x]
        if f.ast.k.d[x] == N_NAME() && rk(rf) == RK_LOCAL() {
            let v = rnum(rf)
            if v >= from && v < to {
                let d = err_at(f, 603, x)
                say(f, "an invariant holds before the first round and behind the last one, where `")
                say_name(f, f.lo.name.d[v])
                say(f, "` has no value; count the rounds (for i in 0..n), or say it with `assert` inside of the loop")
            }
        }
        kids(f.ast, f.ix.stk, x)
    }
}

// forall outside of clauses: xs.all(|x| p) says the same to the machine
fn msg_quant_here(mut f: Front, mut c: Check, n: int) {
    let d = err_at(f, 604, n)
    if f.ast.a.d[n] == 0 { say(f, "`forall`") } else { say(f, "`exists`") }
    say(f, " stands in clauses of contracts and in `assert`, where it may be proved without running")
    why_node(f, d, n)
    say(f, "a value of the program comes from a loop")
    let s = f.ast.c.d[n]
    if f.ast.k.d[s] >= Y_NAME() && f.ast.k.d[s] <= Y_GIVEN() { fix_node(f, d, n, 0) ; say(f, "true") ; return }
    fix_node(f, d, n, 0)
    let brackets = f.ast.k.d[s] == N_RANGE() || f.ast.k.d[s] == N_BIN()
    if brackets { say(f, "(") }
    say_node(f, s)
    if brackets { say(f, ")") }
    if f.ast.a.d[n] == 0 { say(f, ".all(|") } else { say(f, ".any(|") }
    say_name(f, f.ast.b.d[n])
    say(f, "| ")
    say_node(f, f.ast.d.d[n])
    say(f, ")")
}

// forall x: u8 tries all values, which happens only while compiling
fn msg_quant_type(mut f: Front, mut c: Check, n: int) {
    let d = err_at(f, 605, n)
    say(f, "all values of a type are tried only by `assert ... by exhaust`, while the program is compiled")
    why_node(f, d, f.ast.c.d[n])
    say(f, "a range can stand here as well")
    if c.us.claim != 0 { fix_behind(f, d, n, 0) ; say(f, " by exhaust") ; return }
    let s = f.ast.c.d[n]
    mut colon = f.ast.at.d[s]
    while colon > f.ast.at.d[n] && f.src.text.d[colon] != 58 { colon -= 1 }
    fix(f, d, colon, f.ast.to.d[s], 0)
    say(f, " in ")
    let t = f.ast.ty.d[s]
    if t == TY_U8() { say(f, "0..256") ; return }
    if t == TY_I8() { say(f, "-128..128") ; return }
    if t == TY_U16() { say(f, "0..65_536") ; return }
    if t == TY_I16() { say(f, "-32_768..32_768") ; return }
    if t == TY_BOOL() { say(f, "[false, true]") ; return }
    say(f, "?from..?to")
}

// forall x in xs: p, exists b: u8: p
fn ck_quant(mut f: Front, mut c: Check, n: int) -> int {
    let s = f.ast.c.d[n]
    let mark = scope_in(c)
    let k = f.ast.k.d[s]
    if c.contract == 0 && c.us.claim == 0 { msg_quant_here(f, c, n) }
    mut t = TY_ERR()
    if k >= Y_NAME() && k <= Y_GIVEN() {
        t = ck_type(f, c, s)
        if c.us.claim != 2 && (c.us.claim != 0 || c.contract != 0) && t != TY_ERR() { msg_quant_type(f, c, n) }
    } else { if k != N_ERROR() { t = for_items(f, c, n, s) } }
    let v = local_new(f, c, f.ast.b.d[n], n, t, 0, LK_QUANT())
    local_show(f, c, v)
    check_to(f, c, f.ast.d.d[n], TY_BOOL(), WHY_CLAUSE(), n)
    scope_out(f, c, mark)
    return typed(f, c, n, TY_BOOL())
}
