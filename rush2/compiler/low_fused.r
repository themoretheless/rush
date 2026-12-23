// a * b + c with structures rounds once in every field (spec 2.1 rule 5), when the text of both operators is of these shapes:
//
//   fn add(self, o: V) -> V { V(self.x + o.x, self.y + o.y) }            the body is one construction, every field of V stands there once
//   fn mul(self, k: f64) -> V { V(self.x * k, self.y * k) }              every field is a product; a factor is a parameter or a field of one
//
// The fields are floats, or structures whose operators have these shapes too. Only the tree decides, so every way to run a program gives the same
// bits. The prover knows nothing of such values (ob_fuses in oblig_num.r).

// Is node n written as a product, whatever multiplies?
fn is_written_product(f: Front, n: int) -> bool { return f.ast.k.d[n] == N_BIN() && f.ast.a.d[n] == OP_MUL() && f.ast.cv.d[n] == 0 }

// The construction that is the whole body of function d, 0 = there is more, or something else
fn only_made(f: Front, d: int) -> int {
    if !has_body(f, d) || f.de.kind.d[d] != D_FN() { return 0 }
    let node = f.de.node.d[d]
    let clauses = dec(f.ast, node, R_CLAUSES())
    for i in irange(0, list_len(f.ast, clauses)) { if f.ast.a.d[list_at(f.ast, clauses, i)] != CL_WHERE() { return 0 } }
    let body = dec(f.ast, node, R_BODY())
    if f.ast.k.d[body] != N_BLOCK() { return 0 }
    let e = f.ast.b.d[body]
    if e == 0 || list_len(f.ast, f.ast.a.d[body]) != 0 { return 0 }
    return if f.ast.k.d[e] == N_CALL() && f.ast.rf.d[e] == RK_NEW() && f.ast.cv.d[e] == 0 { e } else { 0 }
}
// Parameter i of function d as a factor or a term: i * 65536 + field + 1, 0 behind it = the parameter itself; -1 = something else
fn param_part(mut f: Front, d: int, n: int) -> int {
    if f.ast.cv.d[n] != 0 { return 0 - 1 }
    mut x = n
    mut fld = 0
    if f.ast.k.d[n] == N_FIELD() {
        if rk(f.ast.rf.d[n]) != RK_FIELD() { return 0 - 1 }
        fld = rnum(f.ast.rf.d[n]) + 1
        x = f.ast.a.d[n]
    }
    if f.ast.k.d[x] != N_NAME() || rk(f.ast.rf.d[x]) != RK_LOCAL() || f.ast.cv.d[x] != 0 { return 0 - 1 }
    let i = rnum(f.ast.rf.d[x]) - info(f, d, I_LOCALS())
    return if i < 0 || i >= info(f, d, I_NPAR()) { 0 - 1 } else { i * 65536 + fld }
}

// Has function d with the types args the shape of op (OP_ADD, OP_SUB, OP_MUL)?
fn op_shape(mut f: Front, mut g: Low, d: int, args: int, op: int) -> bool {
    let key = ((d * 64 + op) << 32) + args
    let known = imap_get(g.s.ext.shapes, key)
    if known != 0 { return known == 2 }
    // Whoever comes here again while the answer is made is a structure that contains itself
    imap_put(g.s.ext.shapes, key, 1)
    let pars = g.s.pars
    let old = g.s.args
    sig(f, d)
    g.s.pars = fn_pars(f, d)
    g.s.args = args
    let good = op_shaped(f, g, d, op)
    g.s.pars = pars
    g.s.args = old
    if good { imap_put(g.s.ext.shapes, key, 2) }
    return good
}
fn op_shaped(mut f: Front, mut g: Low, d: int, op: int) -> bool {
    let e = only_made(f, d)
    if e == 0 || info(f, d, I_NPAR()) != 2 || param_mut(f, d, 0) || param_mut(f, d, 1) { return false }
    let ty = ty_of(f, g, e)
    if ty_kind(f, ty) != K_NOM() || is_lanes(f, ty) { return false }
    if f.de.kind.d[f.ty.a.d[ty]] != D_STRUCT() || has_inv(f, f.ty.a.d[ty]) || cty(f, g, info(f, d, I_RESULT())) != ty { return false }
    if op != OP_MUL() { for i in irange(0, 2) { if cty(f, g, tl_at(f.ty, info(f, d, I_PARAMS()), i)) != ty { return false } } }
    let r = row(f, g, ty)
    let nf = g.l.r.nf.d[r]
    let list = f.ast.b.d[e]
    if g.l.r.kind.d[r] != LK_STRUCT() || nf == 0 || nf > 62 || list_len(f.ast, list) != nf { return false }
    mut seen = 0
    for j in irange(0, nf) {
        let a = list_at(f.ast, list, j)
        let k = rnum(f.ast.rf.d[a])
        let x = f.ast.a.d[a]
        if f.ast.c.d[a] == 1 || k >= nf || (seen >> k & 1) == 1 { return false }
        seen += 1 << k
        if f.ast.k.d[x] != N_BIN() || f.ast.a.d[x] != op || f.ast.cv.d[x] != 0 { return false }
        let p = param_part(f, d, f.ast.b.d[x])
        let q = param_part(f, d, f.ast.c.d[x])
        if p < 0 || q < 0 { return false }
        if op != OP_MUL() && (p != k + 1 || q != 65536 + k + 1) { return false }
        let fty = ty_head(f.ty, g.l.f.ty.d[g.l.r.fs.d[r] + k])
        if g.l.f.box.d[g.l.r.fs.d[r] + k] != 0 || ty_of(f, g, x) != fty { return false }
        let to = field_op(f, g, x)
        if to < 0 { if !is_float_ty(fty) || ty_after(f, g, f.ast.b.d[x]) != fty || ty_after(f, g, f.ast.c.d[x]) != fty { return false } }
        else { let real_ = g.s.real ; if !op_shape(f, g, to, real_, op) { return false } }
    }
    return true
}
// The function behind operator x, its types in g.s.real; -1 = the machine
fn field_op(mut f: Front, mut g: Low, x: int) -> int {
    if rk(f.ast.rf.d[x]) != RK_METHOD() { return 0 - 1 }
    let to = fn_real(f, g, rnum(f.ast.rf.d[x]), ctl(f, g, f.ast.xt.d[x]))
    return if to < 0 { 0 - 1 } else { to }
}

// Does operator n (N_BIN, or an N_ASSIGN whose value is b) add or subtract a product of structures with one rounding? The product, 0 = no
fn struct_fuses(mut f: Front, mut g: Low, n: int, op: int, a: int, b: int) -> int {
    if op != OP_ADD() && op != OP_SUB() || rk(f.ast.rf.d[n]) != RK_METHOD() || g.dead == 1 { return 0 }
    let first = a != 0 && is_written_product(f, a)
    if first == is_written_product(f, b) { return 0 }
    let m = if first { a } else { b }
    if rk(f.ast.rf.d[m]) != RK_METHOD() { return 0 }
    let times = field_op(f, g, m)
    if times < 0 { return 0 }
    let targs = g.s.real
    let plus = field_op(f, g, n)
    if plus < 0 { return 0 }
    let pargs = g.s.real
    return if op_shape(f, g, plus, pargs, op) && op_shape(f, g, times, targs, OP_MUL()) { m } else { 0 }
}

// The arguments of product m, evaluated as its call does it: a record of a call
fn fused_args(mut f: Front, mut g: Low, m: int) -> int {
    let to = field_op(f, g, m)
    let c = cl_open(f, g, to, g.s.real, m)
    cl_expr(f, g, c, 0, f.ast.b.d[m])
    if changes_runs(g, f.ast.c.d[m]) { cl_keep(f, g, c, 1) }
    cl_expr(f, g, c, 1, f.ast.c.d[m])
    return c
}
fn arg_place(mut f: Front, mut g: Low, c: int, i: int) -> int {
    if cl_kind(g, c, i) == 2 { return cl_get(g, c, i) }
    let ty = cl_want(f, g, c, i)
    return place_val(g, cl_get(g, c, i), row(f, g, ty), ty)
}
// what: O_FMA, O_FMS or O_FNMA; w: the value that the product of record c is added to, or is subtracted from
fn fused_value(mut f: Front, mut g: Low, n: int, what: int, c: int, w: int, ty: int) -> int {
    if g.dead == 1 { g.s.ar.n = c ; return none_of(f, g, ty) }
    let q = make_new(f, g, row(f, g, ty), ty, n)
    g.m.pos = n
    let one = arg_place(f, g, c, 0)
    let pair = one + (arg_place(f, g, c, 1) << 32)
    fused_fields(f, g, what, cl_d(g, c), cl_args(g, c), pair, place_val(g, w, row(f, g, ty), ty), q)
    g.s.ar.n = c
    return make_val(g, q)
}
// Every field of q: the product that function d makes of its parameters (places: the first + 2^32 * the second), with the same field of w
fn fused_fields(mut f: Front, mut g: Low, what: int, d: int, args: int, pair: int, w: int, q: int) {
    let pars = g.s.pars
    let old = g.s.args
    g.s.pars = fn_pars(f, d)
    g.s.args = args
    let list = f.ast.b.d[only_made(f, d)]
    for j in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, j)
        let k = rnum(f.ast.rf.d[a])
        let x = f.ast.a.d[a]
        let to = field_op(f, g, x)
        let targs = g.s.real
        let u = factor_place(f, g, param_part(f, d, f.ast.b.d[x]), pair)
        let v = factor_place(f, g, param_part(f, d, f.ast.c.d[x]), pair)
        let wk = part_place(f, g, w, k)
        let qk = part_place(f, g, q, k)
        if to >= 0 { fused_fields(f, g, what, to, targs, u + (v << 32), wk, qk) ; continue }
        let s = part(g, place_read(g, u), 0)
        let t = part(g, place_read(g, v), 0)
        let z = part(g, place_read(g, wk), 0)
        place_put(g, qk, val1(g, put3(g, what, num_rty(ty_of(f, g, x)), s, t, z)))
    }
    g.s.pars = pars
    g.s.args = old
}
fn factor_place(mut f: Front, mut g: Low, at: int, pair: int) -> int {
    let p = if at >= 65536 { pair >> 32 } else { pair & 4294967295 }
    let k = at & 65535
    return if k == 0 { p } else { part_place(f, g, p, k - 1) }
}

// a * b + c, c + a * b, a * b - c, c - a * b: the operands are evaluated in the order in which they are written
fn ex_struct_fused(mut f: Front, mut g: Low, n: int, op: int, a: int, b: int, m: int) -> int {
    let ty = ty_of(f, g, n)
    let first = m == a
    let e = if first { b } else { a }
    mut w = no_val()
    if !first {
        w = ex(f, g, e)
        if changes_runs(g, m) { w = mem_snap(f, g, w, ty_after(f, g, e), e) }
    }
    let c = fused_args(f, g, m)
    if first {
        if changes_runs(g, e) { cl_keep(f, g, c, 2) }
        w = ex(f, g, e)
    }
    return fused_value(f, g, n, if op == OP_ADD() { O_FMA() } else if first { O_FMS() } else { O_FNMA() }, c, w, ty)
}
