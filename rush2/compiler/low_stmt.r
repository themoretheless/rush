// Statements and expressions with several ways to their end.

// The value of n goes to d; 0 = only what n does matters
fn go(mut f: Front, mut g: Low, n: int, d: int) {
    if g.dead == 1 || n == 0 { return }
    let k = f.ast.k.d[n]
    if k >= N_LET() && k <= N_TLET() {
        st(f, g, n)
        if d != 0 { leave(f, g, d, no_val(), TY_UNIT(), n) }
        return
    }
    if has_ways(f, n, k) && !gives_place(f, n) {
        go_ways(f, g, n, k, dest_conv(f, g, n, d))
        return
    }
    if d != 0 {
        let c = dest_direct(g, d)
        if c != 0 {
            cond(f, g, n, g.s.ds.a.d[c], g.s.ds.b.d[c])
            g.dead = 1
            return
        }
    }
    let v = ex(f, g, n)
    leave(f, g, d, v, ty_after(f, g, n), n)
}

// The condition behind d when nothing has to be done on the way there; 0 = none
fn dest_direct(g: Low, d: int) -> int {
    mut x = d
    while g.s.ds.k.d[x] == DK_EXIT() {
        if g.s.ends.n > g.s.ds.a.d[x] || g.s.ds.b.d[x] > 0 { return 0 }
        x = g.s.ds.c.d[x]
    }
    if g.s.ds.k.d[x] != DK_COND() || g.s.ds.lev.d[x] != scope_level(g) { return 0 }
    return x
}

fn go_ways(mut f: Front, mut g: Low, n: int, k: int, d: int) {
    if k == N_BLOCK() { go_block(f, g, n, d) ; return }
    if k == N_CALL() { go_call(f, g, n, d) ; return }
    if k == N_IF() || k == N_CONST_IF() { go_if(f, g, n, d) ; return }
    if k == N_MATCH() { go_match(f, g, n, d) ; return }
    if k == N_TRY() { go_try(f, g, n, d) ; return }
    if k == N_BIN() { go_else(f, g, n, d) ; return }
    if k == N_LOOP() { go_loop(f, g, n, d) ; return }
    if k == N_REGION() { go_region(f, g, n, d) ; return }
    if k == N_SCOPE() { go_scope(f, g, n, d) ; return }
    go_attempt(f, g, n, d)
}

// The body of a function or closure; one without a value gives () or Ok(())
fn go_body(mut f: Front, mut g: Low, body: int, d: int, n: int) {
    let want = g.s.ac.rty.d[g.s.act]
    if want == TY_UNIT() || ty_after(f, g, body) == TY_UNIT() {
        go(f, g, body, 0)
        leave_empty(f, g, d, n)
        return
    }
    go(f, g, body, d)
}

// ---- ? and ?? -----------------------------------------------------------------------------------------------------------
fn way_good(f: Front, ty: int) -> int { return if of_lang(f, ty, LANG_OPTION()) { OPT_SOME() } else { RES_OK() } }
fn way_bad(f: Front, ty: int) -> int { return if of_lang(f, ty, LANG_OPTION()) { OPT_NONE() } else { RES_ERR() } }

// Takes the option or result e apart: one join for each side. The answer is the split
fn split_both(mut f: Front, mut g: Low, e: int, ty: int) -> int {
    let s = split_new(f, g, ty, e)
    split_want(g, s, way_good(f, ty))
    split_want(g, s, way_bad(f, ty))
    split_ready(g, s, 0 - 1)
    go(f, g, e, dest_new(g, DK_SPLIT(), s, 0, 0))
    split_dispatch(f, g, s)
    return s
}
// Control goes on where variant i of split s arrives: its content
fn split_side(mut g: Low, s: int, i: int) -> int {
    let v = join_close(g, split_join(g, s, i))
    if g.dead == 0 && v != no_val() && g.s.sp.who.d[s] >= 0 { hold_set(g, v, g.s.sp.who.d[s], 0, 0) }
    return v
}
// Field 0 of the content v of variant i, a value of type ty
fn content_first(mut f: Front, mut g: Low, s: int, i: int, v: int) -> int {
    let q = part_place(f, g, place_val(g, v, lay_variant(g.l, g.s.sp.row.d[s], i), 0), 0)
    return place_get(f, g, q, g.s.sp.node.d[s])
}

fn go_try(mut f: Front, mut g: Low, n: int, d: int) {
    let e = f.ast.a.d[n]
    let ty = ty_after(f, g, e)
    let good = way_good(f, ty)
    let jx = if d == 0 { join_open(g, 0) } else { 0 - 1 }
    let s = split_both(f, g, e, ty)
    let v = split_side(g, s, good)
    if g.dead == 0 {
        if d == 0 { edge_to(g, jx, no_val()) } else {
            let inner = ty_arg(f, ty, 0)
            if inner == TY_UNIT() { leave(f, g, d, no_val(), inner, n) } else { leave(f, g, d, content_first(f, g, s, good, v), inner, n) }
        }
    }
    // The failure leaves the function
    let u = split_side(g, s, way_bad(f, ty))
    if g.dead == 0 {
        let to = ret_out(g)
        let rty = g.s.ac.rty.d[g.s.act]
        if good == OPT_SOME() && of_lang(f, ty, LANG_OPTION()) { leave_variant(f, g, to, rty, OPT_NONE(), variant_of(f, g, rty, OPT_NONE(), no_val(), 0, n), n) }
        else {
            let from = ty_arg(f, ty, 1)
            let want = ty_arg(f, rty, 1)
            mut x = content_first(f, g, s, RES_ERR(), u)
            if from != want { x = error_as(f, g, n, x, from, want) }
            if g.dead == 0 { leave_variant(f, g, to, rty, RES_ERR(), variant_of(f, g, rty, RES_ERR(), x, want, n), n) }
        }
    }
    if d == 0 { join_close(g, jx) } else { g.dead = 1 }
}

// An error of type `from` as one of type `to`: with the function the checker found, or as a value of the general Error
fn error_as(mut f: Front, mut g: Low, n: int, x: int, from: int, to: int) -> int {
    let rf = f.ast.rf.d[n]
    if rk(rf) == RK_DECL() && f.ast.k.d[n] == N_TRY() {
        let d = fn_real(f, g, rnum(rf), ctl(f, g, f.ast.xt.d[n]))
        g.m.pos = n
        return call_with(f, g, d, g.s.real, x, from, 0, 0)
    }
    g.s.out.n = 0
    let h = from_find(f, from, to, g.s.out)
    g.m.pos = n
    if h != 0 { return call_with(f, g, h, g.s.out.d[0], x, from, 0, 0) }
    return error_box(f, g, n, x, from, to)
}

fn go_else(mut f: Front, mut g: Low, n: int, d: int) {
    let a = f.ast.b.d[n]
    let ty = ty_after(f, g, a)
    let good = way_good(f, ty)
    let jx = if d == 0 { join_open(g, 0) } else { 0 - 1 }
    let s = split_both(f, g, a, ty)
    let v = split_side(g, s, good)
    if g.dead == 0 {
        if d == 0 { edge_to(g, jx, no_val()) }
        else if ty_of(f, g, n) == ty { leave_variant(f, g, d, ty, good, v, n) }
        else if ty_of(f, g, n) == TY_UNIT() { leave(f, g, d, no_val(), TY_UNIT(), n) }
        else {
            // bytes.first() ?? n: the number inside becomes the common type of both sides
            let inner = ty_arg(f, ty, 0)
            let both = ty_of(f, g, n)
            let x = content_first(f, g, s, good, v)
            if inner != both && inner >= TY_I8() && inner <= TY_F64() && both >= TY_I8() && both <= TY_F64() { leave(f, g, d, val1(g, num_conv(f, g, n, inner, both, part(g, x, 0))), both, n) }
            else { leave(f, g, d, x, inner, n) }
        }
    }
    split_side(g, s, way_bad(f, ty))
    if g.dead == 0 { go(f, g, f.ast.c.d[n], d) }
    if d == 0 { edge_to(g, jx, no_val()) ; join_close(g, jx) } else { g.dead = 1 }
}

// ---- region { } --------------------------------------------------------------------------------------------------------------
fn go_region(mut f: Front, mut g: Low, n: int, d: int) {
    let level = scope_level(g)
    let s = scope_open(g, MS_REGION(), n)
    go(f, g, f.ast.a.d[n], d)
    if g.dead == 0 { scopes_free(g, level) }
    scope_close(g, s)
}

// ---- statements ------------------------------------------------------------------------------------------------------------------
fn st(mut f: Front, mut g: Low, n: int) {
    if g.dead == 1 { return }
    let k = f.ast.k.d[n]
    g.m.pos = n
    if k == N_LET() { do_let(f, g, n) ; return }
    if k == N_ASSIGN() { do_assign(f, g, n) ; return }
    if k == N_DO() && f.ast.k.d[f.ast.a.d[n]] == N_SPAWN() { do_spawn(f, g, f.ast.a.d[n]) ; return }
    if k == N_DO() && f.ast.k.d[f.ast.a.d[n]] == N_BLOCK() {
        // The same with arguments that are computed here (spawn_apart in check_fn.r)
        let b = f.ast.a.d[n]
        if f.ast.b.d[b] != 0 && f.ast.k.d[f.ast.b.d[b]] == N_SPAWN() {
            let level = g.s.ends.n
            for i in irange(0, list_len(f.ast, f.ast.a.d[b])) { st(f, g, list_at(f.ast, f.ast.a.d[b], i)) }
            if g.dead == 0 { do_spawn(f, g, f.ast.b.d[b]) }
            if g.dead == 0 { ends_run(f, g, level, b) }
            g.s.ends.n = level
            return
        }
    }
    if k == N_DO() { go(f, g, f.ast.a.d[n], 0) ; return }
    if k == N_RETURN() { do_return(f, g, n) ; return }
    if k == N_FOR() { do_for(f, g, n) ; return }
    if k == N_WHILE() { do_while(f, g, n) ; return }
    if k == N_BREAK() { do_break(f, g, n) ; return }
    if k == N_CONTINUE() { do_continue(f, g, n) ; return }
    if k == N_ASSERT() { do_assert(f, g, n) ; return }
    if k == N_TLET() { do_tlet(f, g, n) ; return }
    go(f, g, n, 0)
}

// ---- let ---------------------------------------------------------------------------------------------------------------------------
fn do_let(mut f: Front, mut g: Low, n: int) {
    let p = f.ast.a.d[n]
    let v = f.ast.c.d[n]
    let one = f.ast.k.d[p] == P_BIND() && f.ast.b.d[p] == 0 && rk(f.ast.rf.d[p]) == RK_LOCAL()
    if v == 0 {
        // The value comes later, on every way before it is read
        if one { var_make(f, g, rnum(f.ast.rf.d[p]), cty(f, g, f.lo.ty.d[rnum(f.ast.rf.d[p])]), n) }
        return
    }
    if f.ast.d.d[n] != 0 { let_or(f, g, n, p, v) ; return }
    if f.ast.k.d[v] == N_MUT() && f.ast.cv.d[v] == 0 {
        if ty_kind(f, ty_of(f, g, v)) == K_MUT() {
            // Second names for places
            let before = g.s.pmut
            let q = pl_through(f, g, pl(f, g, f.ast.a.d[v]))
            g.s.pmut = 1
            pat_take(f, g, p, q)
            g.s.pmut = before
            return
        }
    }
    let before = g.s.me.rings.bind
    g.s.me.rings.bind = if one { ring_binding(f, g, v, p) } else { 0 }
    let w = ex(f, g, v)
    g.s.me.rings.bind = before
    if g.dead == 1 { return }
    if one {
        let x = rnum(f.ast.rf.d[p])
        let ty = cty(f, g, f.lo.ty.d[x])
        dim_binding(f, g, f.lo.ty.d[x], w, ty, p)
        // The inaccessible binding of a select only reads its channel.
        // No arm can take it or keep it after the select has finished.
        let borrowed = f.ast.d.d[p] == 2 && of_lang(f, ty, LANG_CHANNEL())
        if borrowed { g.s.me.reads = 1 }
        if g.dead == 0 { var_bind_new(f, g, x, w, ty, f.lo.mu.d[x], n) }
        if borrowed { g.s.me.reads = 0 }
        return
    }
    let ty = ty_after(f, g, v)
    pat_take(f, g, p, place_val(g, w, row(f, g, ty), ty))
}

// let p = v else { .. }
fn let_or(mut f: Front, mut g: Low, n: int, p: int, v: int) {
    let level = g.s.ends.n
    pat_vars(f, g, p)
    // Behind `else` they have no value
    let vars = ends_take(g, level)
    let yes = join_open(g, 0)
    let no = join_open(g, 0)
    let_cond(f, g, p, v, yes, no)
    join_close(g, no)
    go(f, g, f.ast.d.d[n], 0)
    if g.dead == 0 { ice(f, g, "the block of let .. else goes on", n) ; g.dead = 1 }
    join_close(g, yes)
    ends_open(g, vars)
}

// Variable v begins with `value`. One that never changes is the value itself
// A resource closes where its variable ends. Memory may wait for the end of its region
fn ends_resource(mut f: Front, mut g: Low, r: int, ty: int) {
    if g.dead == 0 && g.s.pl.who.d[g.s.vr.pl.d[r]] >= 0 && (mem_bits(f, g, ty) & MV_RES()) != 0 { ints_push(g.s.ends, r) }
}
// `let x = p.load(i)` of a type that lies in memory, like [u32; 2]: the value is the place itself, and nobody tells when p is written next.
// So the variable gets the bytes now
fn raw_bound(mut f: Front, mut g: Low, v: int, ty: int, n: int) -> int {
    if g.dead == 1 || v == no_val() || v != g.s.me.fresh || !row_mem(g, row(f, g, ty)) { return v }
    let q = make_new(f, g, row(f, g, ty), ty, n)
    place_set(f, g, q, v, ty, n)
    return make_val(g, q)
}
// A for-loop or a closure gets an immutable view for one invocation.
// Give it the same lifetime as an ordinary function argument. Storing
// or returning the view still goes through the rules for shared values.
fn visit_view(f: Front, g: Low, v: int, n: int, ty: int) -> bool {
    if f.ast.k.d[n] != P_BIND() || f.ast.b.d[n] != 0 { return false }
    if ty != TY_STR() {
        if ty_kind(f, ty) != K_RUN() { return false }
        let et = run_elem(f, ty)
        if et != TY_STR() && !is_int_ty(et) && !is_float_ty(et) { return false }
    }
    if f.lo.kind.d[v] == LK_PARAM() && f.lo.own.d[v] < 0 { return true }
    if g.s.lp.st.n == 0 { return false }
    let x = g.s.lp.st.d[g.s.lp.st.n - 1]
    return f.ast.a.d[g.s.lp.node.d[x]] == n
}

fn var_bind_new(mut f: Front, mut g: Low, v: int, value0: int, ty: int, mu: int, n: int) {
    let value = raw_bound(f, g, value0, ty, n)
    let r = var_row(f, g, v)
    let rw = row(f, g, ty)
    g.s.vr.ty.d[r] = ty
    let read = g.s.me.reads == 1
    if g.dead == 1 { g.s.vr.pl.d[r] = place_val(g, none_of(f, g, ty), rw, ty) ; return }
    // The owner of a resource needs a place that can be emptied when the resource goes to somebody else
    if mu == 0 && (read || (mem_bits(f, g, ty) & MV_RES()) == 0) {
        let kind = if visit_view(f, g, v, n, ty) { MK_TEMP() } else { MK_LOCAL() }
        let kept = mem_let(f, g, value, ty, kind, n, f.lo.name.d[v])
        g.s.vr.pl.d[r] = place_val(g, kept, rw, ty)
        g.s.pl.who.d[g.s.vr.pl.d[r]] = holder(g, kept)
        if kept != no_val() && (of_lang(f, ty, LANG_LIST()) || ty_kind(f, ty) == K_RUN()) {
            record_extent(f, g, run_elem(f, ty), part(g, kept, 0), part(g, kept, 1))
        }
        return
    }
    let x = mem_var(f, g, MK_LOCAL(), ty, n, f.lo.name.d[v])
    if mu != 0 { mem_turns(g, x, 1) }
    let p = var_room(g, v, rw, ty)
    place_hold(g, p, x, 0, 0)
    g.s.vr.pl.d[r] = p
    place_put(g, p, mem_get(f, g, x, 0, value, ty, n))
    if !read { ends_resource(f, g, r, ty) }
}

// `out = out + x + "\n"` with a String: the old text is not used again, so it grows in place, as with `out += x; out += "\n"` (spec 2.2). Not
// when a part behind the first one mentions the variable, itself or through a closure
fn text_grows(mut f: Front, mut g: Low, p: int, v: int) -> bool {
    if f.ast.k.d[v] != N_BIN() || rk(f.ast.rf.d[p]) != RK_LOCAL() || !of_lang(f, ty_after(f, g, p), LANG_STRING()) { return false }
    let w = g.s.fa.w.n
    mut x = v
    mut good = is_text_ty(f, ty_after(f, g, v))
    while f.ast.k.d[x] == N_BIN() && good {
        good = f.ast.a.d[x] == OP_ADD() && f.ast.rf.d[x] == 0 && is_text_ty(f, ty_of(f, g, x))
        ints_push(g.s.fa.w, f.ast.c.d[x])
        x = f.ast.b.d[x]
    }
    if f.ast.k.d[x] != N_NAME() || f.ast.rf.d[x] != f.ast.rf.d[p] { good = false }
    while g.s.fa.w.n > w {
        let y = ints_pop(g.s.fa.w)
        if !good { continue }
        if f.ast.k.d[y] == N_NAME() {
            if f.ast.rf.d[y] == f.ast.rf.d[p] { good = false }
            else if rk(f.ast.rf.d[y]) == RK_LOCAL() { if ty_kind(f, ty_of(f, g, y)) == K_FN() || ty_kind(f, ty_of(f, g, y)) == K_DFN() { good = false } }
        }
        kids(f.ast, g.s.fa.w, y)
    }
    g.s.fa.w.n = w
    return good
}
fn text_chain(mut f: Front, mut g: Low, n: int, p: int, v: int) {
    if f.ast.k.d[f.ast.b.d[v]] == N_BIN() { text_chain(f, g, n, p, f.ast.b.d[v]) }
    let c = f.ast.c.d[v]
    if text_integer(f, g, n, p, c) { return }
    let ty = ty_after(f, g, c)
    let x = mem_snap(f, g, ex(f, g, c), ty, c)
    if g.dead == 1 { return }
    text_add(f, g, target(f, g, p), x, ty, n)
}

// ---- assignment ------------------------------------------------------------------------------------------------------------------------
// From left to right: the indices of the place, the value, then the place is looked up and tested, so that no test is older than the value
fn do_assign(mut f: Front, mut g: Low, n: int) {
    let p = f.ast.a.d[n]
    let v = f.ast.c.d[n]
    if f.ast.b.d[n] != 0 { assign_change(f, g, n, p, f.ast.b.d[n], v) ; return }
    let k = f.ast.k.d[p]
    if k == N_NAME() && f.ast.rf.d[p] == 0 { go(f, g, v, 0) ; return }
    if k == N_TUPLE() { assign_parts(f, g, n, p, v) ; return }
    if k == N_NAME() { if text_grows(f, g, p, v) { text_chain(f, g, n, p, v) ; return } }
    if k == N_INDEX() && rk(f.ast.rf.d[p]) == RK_METHOD() {
        if set_takes_value(f, rnum(f.ast.rf.d[p])) { assign_key(f, g, p, v) ; return }
    }
    let base = g.s.kept.n
    let own = g.s.wk.n
    if !quiet(f, g, v) { keep_index(f, g, p) }
    let x = ex(f, g, v)
    let ty = ty_after(f, g, v)
    keep_use(g, own)
    let writes = g.s.ext.written.n
    if is_piece(f, g, p) { piece_put(f, g, p, x, ty, n) }
    else if k == N_INDEX() && f.ast.rf.d[p] == 0 && index_part(f, p) { part_put(f, g, p, x, n) } else { assign_value(f, g, p, x, ty, n) }
    dim_written(f, g, writes, n)
    g.s.kept.n = base
}

// The place an assignment changes
fn target(mut f: Front, mut g: Low, p: int) -> int { return pl_through(f, g, pl(f, g, p)) }

// Retain the enclosing structures while looking up the place. In
// layers[next()].projection.w = v, next() must only be called once.
fn field_target(mut f: Front, mut g: Low, p: int) -> int {
    let k = f.ast.k.d[p]
    let cv = f.ast.cv.d[p] & 4294967295
    if cv != 0 && cv != CV_FREEZE() { return target(f, g, p) }
    if k == N_INDEX() && f.ast.rf.d[p] == 0 && !index_part(f, p) {
        let parent = f.ast.a.d[p]
        if elem_of(f, ty_under(f, g, parent)) != 0 {
            let container = field_target(f, g, parent)
            if g.dead == 1 { return container }
            return field_view(f, g, p, pl_element_in(f, g, p, container))
        }
    }
    if (k != N_FIELD() && k != N_TUPAT()) || rk(f.ast.rf.d[p]) != RK_FIELD() { return target(f, g, p) }
    let of = field_target(f, g, f.ast.a.d[p])
    if g.dead == 1 { return of }
    let ty = g.s.pl.ty.d[of]
    if dim_layer(f, ty) {
        ints_push(g.s.ext.written, of)
        ints_push(g.s.ext.written, 0)
    }
    return field_view(f, g, p, pl_field(f, g, p, of))
}

// An indexed List lends a mutable run. Reuse the place already found
// on the way down, including the compiler's ordinary view conversion.
fn field_view(mut f: Front, mut g: Low, n: int, p: int) -> int {
    if f.ast.cv.d[n] == 0 || g.dead == 1 { return pl_through(f, g, p) }
    let v = conv_all(f, g, n, place_get(f, g, p, n))
    return place_given(f, g, v, ty_after(f, g, n))
}

fn assign_value(mut f: Front, mut g: Low, p: int, v: int, ty: int, n: int) {
    if g.dead == 1 { return }
    let k = f.ty.kind.d[ty]
    if k != K_NOM() && k != K_TUPLE() { assign_to(f, g, target(f, g, p), v, ty, n) ; return }
    let q = field_target(f, g, p)
    dim_binding(f, g, f.ast.ty.d[p], v, ty, p)
    assign_to(f, g, q, v, ty, n)
}

// Check a tuple assignment or a call as a whole. Two fields sharing
// a dimension can change their size together.
fn dim_written(mut f: Front, mut g: Low, from: int, n: int) {
    while g.s.ext.written.n > from {
        let x = ints_pop(g.s.ext.written)
        let q = ints_pop(g.s.ext.written)
        if g.dead == 1 { continue }
        let ty = g.s.pl.ty.d[q]
        if x < 0 {
            let p = place_twin(g, q)
            g.s.pl.ty.d[p] = 0 - x
            let r = row(f, g, 0 - x)
            g.s.pl.row.d[p] = r
            dim_narrow(f, g, p, ty, n, 0)
        }
        else if x == 0 { dim_struct(f, g, ty, q, n) }
        else { dim_binding(f, g, f.ast.ty.d[x], place_read(g, q), ty, x) }
    }
}

// Neither what an expression does nor when it is done can be told from outside
fn quiet(f: Front, g: Low, v: int) -> bool { return !changes_runs(g, v) && !has_call(g, v) }

// The indices on the way to place p, computed now for later
fn keep_index(mut f: Front, mut g: Low, p: int) {
    let k = f.ast.k.d[p]
    if k == N_FIELD() || k == N_TUPAT() { if rk(f.ast.rf.d[p]) == RK_FIELD() { keep_index(f, g, f.ast.a.d[p]) } ; return }
    if k != N_INDEX() { return }
    keep_index(f, g, f.ast.a.d[p])
    let list = f.ast.b.d[p]
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        let kx = f.ast.k.d[x]
        if kx == N_RANGE() { keep_one(f, g, f.ast.a.d[x]) ; keep_one(f, g, f.ast.b.d[x]) }
        else if kx == N_FROMEND() { keep_one(f, g, f.ast.a.d[x]) }
        else { keep_one(f, g, x) }
    }
}
fn keep_one(mut f: Front, mut g: Low, x0: int) {
    if x0 == 0 { return }
    let x = if f.ast.k.d[x0] == N_FROMEND() { f.ast.a.d[x0] } else { x0 }
    if f.ast.k.d[x] == N_INT() { return }
    let v = mem_snap(f, g, ex(f, g, x), ty_after(f, g, x), x)
    ints_push(g.s.wk, x)
    ints_push(g.s.wk, v)
}
// They are used from now on instead of computing them
fn keep_use(mut g: Low, from: int) {
    mut i = from
    while i < g.s.wk.n {
        ints_push(g.s.kept, g.s.wk.d[i])
        ints_push(g.s.kept, g.s.act)
        ints_push(g.s.kept, g.s.wk.d[i + 1])
        i += 2
    }
    g.s.wk.n = from
}

// Place q gets the value v instead of the one it had
fn assign_to(mut f: Front, mut g: Low, q: int, v: int, ty: int, n: int) {
    if g.dead == 1 || v == no_val() { return }
    let who = g.s.pl.who.d[q]
    if g.s.pl.k.d[q] == PW_VAL() && !place_mem(g, q) { ice(f, g, "a value is changed that has no place", n) ; return }
    // The value may be in the place that is given back now (xs[i] = xs[j]): then it is taken before
    mut x = v
    if who >= 0 && holder(g, v) >= 0 && traced(f, g, ty) {
        if (lent_base(g, holder(g, v), hold_path(g, v)) & 4294967295) == (lent_base(g, who, g.s.pl.path.d[q]) & 4294967295) { x = mem_snap(f, g, v, ty, n) }
    }
    if who >= 0 {
        if traced(f, g, ty) {
            raw_change(g, who, g.s.pl.path.d[q], g.s.pl.way.d[q])
            mem_at(g)
            let s = mt_set(g.t, who, g.s.pl.path.d[q], n)
            if mem_answers(g) { if mt_give(g.t, s) { give_back(f, g, place_now(g, q), ty, region_place(g, mt_region(g.t, s), q)) } }
        } else if g.s.pl.k.d[q] == PW_MEM() { mem_write(g, q, 0, n) } else if g.s.pl.k.d[q] == PW_COL() { mem_write(g, q, MF_BELOW(), n) }
    }
    place_set(f, g, q, x, ty, n)
}

// (a, b) = (b, a): all values first, then from left to right
fn assign_parts(mut f: Front, mut g: Low, n: int, p: int, v: int) {
    let list = f.ast.a.d[p]
    let count = list_len(f.ast, list)
    let ty = ty_after(f, g, v)
    let base = g.s.kept.n
    let own = g.s.wk.n
    if !quiet(f, g, v) { for i in irange(0, count) { keep_index(f, g, list_at(f.ast, list, i)) } }
    let w = g.s.w2.n
    if f.ast.k.d[v] == N_TUPLE() && f.ast.cv.d[v] == 0 {
        // Each part is a value of its own: an exchange copies nothing
        let vs = f.ast.a.d[v]
        for i in irange(0, count) {
            let e = list_at(f.ast, vs, i)
            let u = mem_snap(f, g, ex(f, g, e), ty_after(f, g, e), e)
            ints_push(g.s.w2, u)
        }
    } else {
        let u = mem_snap(f, g, ex(f, g, v), ty, v)
        let q = place_val(g, u, row(f, g, ty), ty)
        for i in irange(0, count) { ints_push(g.s.w2, if g.dead == 1 { 0 } else { place_get(f, g, part_place(f, g, q, i), n) }) }
    }
    keep_use(g, own)
    let writes = g.s.ext.written.n
    for i in irange(0, count) {
        if g.dead == 0 {
            let e = list_at(f.ast, list, i)
            assign_value(f, g, e, g.s.w2.d[w + i], tuple_item(f, ty, i), n)
        }
    }
    dim_written(f, g, writes, n)
    g.s.w2.n = w
    g.s.kept.n = base
}
fn tuple_item(mut f: Front, ty: int, i: int) -> int { return ty_head(f.ty, tl_at(f.ty, f.ty.a.d[ty], i)) }

// m[k] = v through the function `set` of the container
fn set_takes_value(mut f: Front, d: int) -> bool { sig(f, d) ; return info(f, d, I_NPAR()) == 3 }
fn assign_key(mut f: Front, mut g: Low, p: int, v: int) {
    let to = fn_real(f, g, rnum(f.ast.rf.d[p]), ctl(f, g, f.ast.xt.d[p]))
    if to < 0 { ice(f, g, "an index without a function", p) ; return }
    let c = index_open(f, g, p, to)
    if changes_runs(g, v) { cl_keep(f, g, c, 2) }
    cl_expr(f, g, c, 2, v)
    cl_go(f, g, c, 0)
}

// xs[a..b] = ys: as many elements, and the two may overlap
fn part_put(mut f: Front, mut g: Low, p: int, v: int, n: int) {
    let to = ex_part(f, g, p)
    if g.dead == 1 { return }
    let ety = run_elem(f, ty_of(f, g, p))
    let count = real(g, part(g, to, 1))
    must(g, icmp(g, C_EQ(), T_I64(), count, part(g, v, 1)), site_at(f, g, K_SLICE(), n))
    if g.dead == 1 { return }
    let size = row_of_size(f, g, ety)
    if mem_bits(f, g, ety) == 0 {
        mem_use(g, v, n)
        let q = run_place(f, g, to, ety, num(g, 0))
        mem_write(g, q, 0, n)
        let x = real(g, part(g, to, 0))
        let y = real(g, part(g, v, 0))
        emit(g.m, O_MCOPY(), T_NONE(), x, y, real(g, iop(g, O_MUL(), T_I64(), count, num(g, size))), 0, 0)
        return
    }
    let c = count_open(g, num(g, 0), count, g.w.n)
    let i = count_at(g, c)
    let e = place_get(f, g, run_place(f, g, v, ety, i), n)
    assign_to(f, g, run_place(f, g, to, ety, i), e, ety, n)
    count_close(g, c)
}
// p op= v: the indices of the place, the value, then the place is looked up once, read and changed
fn assign_change(mut f: Front, mut g: Low, n: int, p: int, op: int, v: int) {
    if acc_add(f, g, n, p, op, v) { return }
    if op == OP_ADD() && f.ast.rf.d[n] == 0 && text_integer(f, g, n, p, v) { return }
    let base = g.s.kept.n
    let own = g.s.wk.n
    let vty = ty_after(f, g, v)
    if !quiet(f, g, v) { keep_index(f, g, p) }
    // x += a * b rounds once: the two factors are the value
    if op == OP_ADD() && f.ast.rf.d[n] == 0 && ftext_plain(f, g, v) {
        if of_lang(f, ty_after(f, g, p), LANG_STRING()) {
            let from = g.s.w2.n
            ftext_values(f, g, f.ast.a.d[v])
            keep_use(g, own)
            let to = target(f, g, p)
            g.s.kept.n = base
            ftext_pieces(f, g, to, f.ast.a.d[v], from, n)
            return
        }
    }
    let fused = is_float_ty(vty) && (op == OP_ADD() || op == OP_SUB()) && is_product(f, g, v)
    mut x = 0
    let record = if fused { 0 } else { struct_fuses(f, g, n, op, 0, v) }
    if record != 0 {
        // The same for structures: the arguments of the product wait in a record
        x = fused_args(f, g, v)
        cl_keep(f, g, x, 2)
    } else if fused {
        let a = part(g, ex(f, g, f.ast.b.d[v]), 0)
        x = val2(g, a, part(g, ex(f, g, f.ast.c.d[v]), 0))
    } else { x = mem_snap(f, g, ex(f, g, v), vty, v) }
    keep_use(g, own)
    let q = target(f, g, p)
    g.s.kept.n = base
    let ty = g.s.pl.ty.d[q]
    if g.dead == 1 { return }
    if record != 0 {
        let was = place_get(f, g, q, n)
        assign_to(f, g, q, fused_value(f, g, n, if op == OP_ADD() { O_FMA() } else { O_FNMA() }, x, was, ty), ty, n)
        return
    }
    if of_lang(f, ty, LANG_STRING()) && f.ast.rf.d[n] == 0 { text_add(f, g, q, x, vty, n) ; return }
    let old = place_get(f, g, q, n)
    g.m.pos = n
    mut r = 0
    if fused {
        let was = num_conv(f, g, n, ty, vty, part(g, old, 0))
        let sum = put3(g, if op == OP_ADD() { O_FMA() } else { O_FNMA() }, num_rty(vty), part(g, x, 0), part(g, x, 1), was)
        r = val1(g, num_conv(f, g, n, vty, ty, sum))
    } else { r = changed_value(f, g, n, op, ty, old, x, vty) }
    assign_to(f, g, q, r, ty, n)
}

// old op x as a value of type ty; x has the type vty
fn changed_value(mut f: Front, mut g: Low, n: int, op: int, ty: int, old: int, x: int, vty: int) -> int {
    if rk(f.ast.rf.d[n]) == RK_METHOD() {
        let to = fn_real(f, g, rnum(f.ast.rf.d[n]), ctl(f, g, f.ast.xt.d[n]))
        if to < 0 { return op_machine(f, g, n, op, ty, old, x) }
        let c = cl_open(f, g, to, g.s.real, n)
        cl_val(f, g, c, 0, old, ty, n)
        cl_val(f, g, c, 1, x, vty, n)
        return cl_go(f, g, c, 0 - 1)
    }
    if is_lanes(f, ty) { return simd_op(f, g, n, op, old, ty, x, vty) }
    let y = part(g, x, 0)
    if op == OP_SHL() || op == OP_SHR() { return val1(g, ar_bin(f, g, n, op, ty, part(g, old, 0), widen(g, vty, y))) }
    let r = ar_bin(f, g, n, op, vty, num_conv(f, g, n, ty, vty, part(g, old, 0)), y)
    return val1(g, num_conv(f, g, n, vty, ty, r))
}

// A product written here; the caller knows that it is a float. In generic code the operator may be one of a trait and still a number is meant
fn is_product(mut f: Front, mut g: Low, n: int) -> bool {
    return f.ast.k.d[n] == N_BIN() && f.ast.a.d[n] == OP_MUL() && f.ast.cv.d[n] == 0 && by_machine(f, g, n)
}
fn by_machine(mut f: Front, mut g: Low, n: int) -> bool {
    let ref = f.ast.rf.d[n]
    if ref == 0 { return true }
    if rk(ref) != RK_METHOD() { return false }
    let own = f.de.own.d[rnum(ref)]
    if own == 0 || f.de.kind.d[own] != D_TRAIT() { return false }
    return fn_real(f, g, rnum(ref), ctl(f, g, f.ast.xt.d[n])) < 0
}

// ---- assert --------------------------------------------------------------------------------------------------------------------------------
fn do_assert(mut f: Front, mut g: Low, n: int) {
    let c = f.ast.a.d[n]
    let text = f.ast.b.d[n]
    if f.ast.c.d[n] == 1 { kv_proof(f, g, n) ; return }
    if !chk_wanted(f, g, n, K_ASSERT()) {
        // Proved: what the condition does stays
        if !quiet(f, g, c) { go(f, g, c, 0) }
        return
    }
    let sure = g.s.ext.say.sure
    if tells_sides(f, g, c) {
        assert_told(f, g, n, c, text)
        g.s.ext.say.sure = sure
        return
    }
    if text == 0 {
        let v = ex(f, g, c)
        g.s.ext.say.sure = sure
        if g.dead == 0 { must(g, part(g, v, 0), site_at(f, g, K_ASSERT(), n)) }
        return
    }
    cond_vars(f, g, c)
    let yes = join_open(g, 0)
    let no = join_open(g, 0)
    cond(f, g, c, yes, no)
    join_close(g, no)
    let t = ex(f, g, text)
    g.s.ext.say.sure = sure
    if g.dead == 0 { fail_text(f, g, K_ASSERT(), t, n) }
    join_close(g, yes)
}

// The task ends with the text v
fn fail_text(mut f: Front, mut g: Low, kind: int, v: int, n: int) {
    if g.dead == 1 { return }
    let known = text_known(g, v)
    if known >= 0 { trap(g, site_text(f, g, kind, n, known)) ; return }
    let x = real(g, part(g, v, 0))
    let y = real(g, part(g, v, 1))
    let at = ints_push(g.m.pool, x)
    ints_push(g.m.pool, y)
    // c: the place, for a kernel, which cannot put a text together and stops with a check instead (gpu_stops)
    emit(g.m, O_CALLX(), T_NONE(), at, 2, site_at(f, g, kind, n), name_of_str(g.m.names, "rt_panic"), bor(A_NORET(), A_COLD()))
    emit(g.m, O_UNREACH(), T_NONE(), 0 - 1, 0 - 1, 0 - 1, 0, 0)
    g.dead = 1
}
