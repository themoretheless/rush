// Constant numbers. A number has no type until it is used; the rules are those of spec 2.6.
//
// An integer constant is open inside of its statement only: what nobody asked for by then is an int. `let dt = 0.1` gives the
// number a name: at every use the name is replaced by the number, so nothing behind the checker knows such names. A float under
// `mut` stays open and gets the type of the first float that meets it.

fn NUM_LARGEST() -> int { return 64 }   // nodes of a number with a name; what is longer is an ordinary variable

// Nodes of a number expression, 0 = x is something else: numbers, their names, operations on them
fn number_size(f: Front, x: int, depth: int) -> int {
    let k = f.ast.k.d[x]
    if k == N_INT() || k == N_FLOAT() { return 1 }
    if depth > 20 { return 0 }
    if k == N_BLOCK() && f.ast.a.d[x] == 0 && f.ast.b.d[x] != 0 { return number_size(f, f.ast.b.d[x], depth + 1) }
    if k == N_NAME() {
        let r = f.ast.rf.d[x]
        return b2i(rk(r) == RK_DECL() && has_flag(f, rnum(r), DF_NUMBER()))
    }
    if k == N_UN() && f.ast.a.d[x] != OP_NOT() {
        let u = number_size(f, f.ast.b.d[x], depth + 1)
        if u == 0 { return 0 }
        return u + 1
    }
    if k == N_BIN() && f.ast.a.d[x] <= OP_SHR() {
        let a = number_size(f, f.ast.b.d[x], depth + 1)
        if a == 0 { return 0 }
        let b = number_size(f, f.ast.c.d[x], depth + 1)
        if b == 0 { return 0 }
        return a + b + 1
    }
    return 0
}

// A copy of the number expression x that stands where the name was used; 0 = a name in it means something else here
fn number_copy(mut f: Front, c: Check, x: int, at: int, to: int, ref: int) -> int {
    let k = f.ast.k.d[x]
    let a = f.ast.a.d[x]
    let b = f.ast.b.d[x]
    if k == N_BLOCK() { return number_copy(f, c, b, at, to, ref) }
    if k == N_NAME() {
        if c.vis.d[a] != 0 { return 0 }
        return node3(f.ast, k, at, to, a, 0, 0)
    }
    if k == N_UN() {
        let u = number_copy(f, c, b, at, to, ref)
        if u == 0 { return 0 }
        return node3(f.ast, k, at, to, a, u, 0)
    }
    if k == N_BIN() {
        let l = number_copy(f, c, b, at, to, ref)
        if l == 0 { return 0 }
        let r = number_copy(f, c, f.ast.c.d[x], at, to, ref)
        if r == 0 { return 0 }
        return node3(f.ast, k, at, to, a, l, r)
    }
    let y = node3(f.ast, k, at, to, a, b, 0)
    f.ast.rf.d[y] = ref
    return y
}

// Node n is the name of a number with the value x: it becomes the number. False: it stays a variable
fn number_again(mut f: Front, mut c: Check, n: int, x: int) -> bool {
    let ref = f.ast.rf.d[n]
    let y = number_copy(f, c, x, f.ast.at.d[n], f.ast.to.d[n], ref)
    if y == 0 { return false }
    let k = f.ast.k.d[y]
    let a = f.ast.a.d[y]
    let b = f.ast.b.d[y]
    let r = f.ast.c.d[y]
    f.ast.k.d[n] = k
    f.ast.a.d[n] = a
    f.ast.b.d[n] = b
    f.ast.c.d[n] = r
    // Numbers remember whose name they were; at an operation a reference means something else
    if k != N_INT() && k != N_FLOAT() { f.ast.rf.d[n] = 0 }
    return true
}

// A literal, its negative, or a name of one
fn one_number(f: Front, v: int) -> bool {
    mut x = v
    for i in irange(0, 20) {
        let k = f.ast.k.d[x]
        if k == N_INT() || k == N_FLOAT() || k == N_NAME() { return true }
        if (k == N_UN() && f.ast.a.d[x] == OP_NEG()) || (k == N_BLOCK() && f.ast.a.d[x] == 0 && f.ast.b.d[x] != 0) { x = f.ast.b.d[x] } else { return false }
    }
    return false
}

// `let p = v` made variable x: when v is a number, x is its name
fn number_named(mut f: Front, mut c: Check, p: int, v: int, x: int) {
    if f.ast.b.d[p] != 0 || f.ast.c.d[p] != 0 { return }
    let size = number_size(f, v, 0)
    let own = ty_head(f.ty, f.lo.ty.d[x])
    // A u64 has got its type written already
    if size == 0 || (own != TY_INT() && var_class(f, own) != VC_FLOAT()) { return }
    // let c = a * a with floats is the rounded product: written in its place it would be rounded once together with what stands beside it
    // (spec 2.1, rule 5). Such a name is a variable of the type of the first float that meets it
    if own != TY_INT() && !one_number(f, v) { return }
    if size <= NUM_LARGEST() { c.us.num.d[x - c.lo0] = v }
    // The variable itself, for tools that show its type
    let h = ty_head(f.ty, f.lo.ty.d[x])
    if var_class(f, h) == VC_FLOAT() { var_bind(f, h, TY_F64()) }
}

// -1, or a name of it
fn below_zero(f: Front, c: Check, n: int) -> bool {
    mut x = n
    if f.ast.k.d[x] == N_NAME() {
        let v = c.vis.d[f.ast.a.d[x]]
        if v == 0 || v < c.lo0 { return false }
        x = c.us.num.d[v - c.lo0]
        if x == 0 { return false }
    }
    return f.ast.k.d[x] == N_UN() && f.ast.a.d[x] == OP_NEG() && f.ast.k.d[f.ast.b.d[x]] == N_INT()
}

// Integers inside of a value that gets a name: their type is decided now
fn ints_close(mut f: Front, ty: int, depth: int) {
    let t = ty_head(f.ty, ty)
    if (f.ty.flags.d[t] & TF_VAR()) == 0 || depth > 12 { return }
    let k = f.ty.kind.d[t]
    if k == K_VAR() {
        if f.ty.vclass.d[f.ty.a.d[t]] == VC_INT() { var_bind(f, t, TY_INT()) }
        return
    }
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() || k == K_MUT() { ints_close(f, f.ty.a.d[t], depth + 1) ; return }
    mut list = 0
    if k == K_TUPLE() { list = f.ty.a.d[t] }
    if k == K_NOM() { list = f.ty.b.d[t] }
    for i in irange(0, tl_len(f.ty, list)) { ints_close(f, tl_at(f.ty, list, i), depth + 1) }
}

// The end of a statement: integers made since variable `from` that nobody asked for, and the bounds that waited for them
fn statement_ends(mut f: Front, mut c: Check, from: int, waits: int) {
    if f.ty.vto.n == from { return }
    // A bound may ask for a float where the program wrote 2
    if c.wait.n > waits { bounds_choose(f, c, waits) }
    for v in irange(from, f.ty.vto.n) { if f.ty.vto.d[v] == 0 && f.ty.vclass.d[v] == VC_INT() { f.ty.vto.d[v] = TY_INT() } }
    if c.wait.n > waits { waits_run(f, c, waits, false) }
}

// The unknown type t is needed now: xs.sum() - 1.0 with a list of open floats. The bounds that wait for these floats say what t is
fn type_needed(mut f: Front, mut c: Check, t: int) -> int {
    let h = ty_head(f.ty, t)
    if var_class(f, h) != VC_ANY() || c.wait.n == 0 { return h }
    mut i = c.wait.n - 5
    while i >= 0 {
        if c.wait.d[i + 3] == WHY_BOUND() {
            let u = ty_head(f.ty, c.wait.d[i + 1])
            let b = c.wait.d[i + 2]
            if var_class(f, u) > VC_ANY() && ty_holds(f, b, f.ty.a.d[h], 0) {
                if var_class(f, u) == VC_INT() { var_bind(f, u, TY_INT()) } else { var_bind(f, u, TY_F64()) }
                f.ix.at = f.ast.at.d[c.wait.d[i]]
                bound_ok(f, ty_head(f.ty, u), ty_full(f.ty, b))
                return ty_head(f.ty, h)
            }
        }
        i -= 5
    }
    return h
}

fn bounds_choose(mut f: Front, mut c: Check, first: int) {
    mut i = first
    while i < c.wait.n {
        let h = ty_head(f.ty, c.wait.d[i + 1])
        if c.wait.d[i + 3] == WHY_BOUND() && var_class(f, h) > VC_ANY() {
            f.ix.at = f.ast.at.d[c.wait.d[i]]
            bound_ok(f, h, ty_full(f.ty, c.wait.d[i + 2]))
        }
        i += 5
    }
}

// Numbers alone, and none of the operations that only integers have: such an expression may be done in a float type
fn floats_too(f: Front, n: int) -> bool {
    mut x = n
    for i in irange(0, 900) {
        let k = f.ast.k.d[x]
        if k == N_INT() || k == N_FLOAT() { return true }
        if k == N_NAME() || k == N_FIELD() { return const_expr(f, x) }
        if (k == N_UN() && f.ast.a.d[x] == OP_NEG()) || (k == N_BLOCK() && f.ast.a.d[x] == 0 && f.ast.b.d[x] != 0) {
            x = f.ast.b.d[x]
            continue
        }
        if k != N_BIN() || f.ast.a.d[x] > OP_REM() || f.ast.rf.d[x] != 0 { return false }
        let r = f.ast.c.d[x]
        if f.ast.k.d[r] != N_INT() && f.ast.k.d[r] != N_FLOAT() { if !floats_too(f, r) { return false } }
        x = f.ast.b.d[x]
    }
    return false
}

// best.max(x): x is the first float that meets the variable `best`. x is read here and not a second time by the call
fn float_meets(mut f: Front, mut c: Check, n: int, t: int) {
    let list = f.ast.b.d[n]
    if list_len(f.ast, list) == 0 { return }
    let a = list_at(f.ast, list, 0)
    let x = f.ast.a.d[a]
    let k = f.ast.k.d[x]
    if f.ast.b.d[a] != 0 || f.ast.c.d[a] != 0 || k == N_CLOSURE() || k == N_MUT() { return }
    let u = ty_head(f.ty, check_hint(f, c, x, t))
    c.us.early = x
    if u == TY_F32() || u == TY_F64() { var_bind(f, t, u) }
    if u == TY_F16() || u == TY_BF16() { var_bind(f, t, TY_F32()) }
}

// ---- mut s = 0 that gets a float -----------------------------------------------------------------------------------------------
// x is used where only an integer makes sense: a variable there did not begin as an integer by mistake
fn int_use(f: Front, mut c: Check, x: int) {
    if f.ast.k.d[x] != N_NAME() { return }
    let r = f.ast.rf.d[x]
    if rk(r) == RK_LOCAL() && rnum(r) >= c.lo0 { c.us.asint.d[rnum(r) - c.lo0] = 1 }
}

// The repair at the declaration: mut s = 0 becomes mut s = 0.0. Whether it is certain is known when the body has been read
fn fix_start(mut f: Front, mut c: Check, d: int, root: int) -> bool {
    if root == 0 || root < c.lo0 { return false }
    if !made_alone(f, c, root) { return false }
    let s = made_by(c, root)
    let v = f.ast.c.d[s]
    if f.ast.b.d[s] != 0 || v == 0 { return false }
    mut x = v
    if f.ast.k.d[x] == N_UN() && f.ast.a.d[x] == OP_NEG() { x = f.ast.b.d[x] }
    if f.ast.k.d[x] != N_INT() || rk(f.ast.rf.d[x]) == RK_LOCAL() { return false }
    let at = f.ast.at.d[x]
    // 0x10 cannot have a point behind it
    for i in irange(at, f.ast.to.d[x]) {
        let b = f.src.text.d[i]
        if (b < 48 || b > 57) && b != 95 { return false }
    }
    let r = fix(f, d, at, f.ast.to.d[x], 0)
    say_source(f, at, f.ast.to.d[x])
    say(f, ".0")
    fix_title(f, r)
    say(f, "it is a float from the beginning")
    ints_push(c.us.starts, r)
    ints_push(c.us.starts, root)
    return true
}

fn starts_sure(mut f: Front, mut c: Check) {
    mut i = 0
    while i < c.us.starts.n {
        let r = c.us.starts.d[i]
        if c.us.asint.d[c.us.starts.d[i + 1] - c.lo0] == 0 && r < f.dg.xsafe.n { f.dg.xsafe.d[r] = 1 }
        i += 2
    }
    c.us.starts.n = 0
}

// let h = 0xcbf29ce484222325 fits into u64 only: the type is written
fn number_large(mut f: Front, p: int, v: int, t: int) {
    if f.ast.k.d[v] != N_INT() || f.ast.b.d[v] == 0 || var_class(f, t) != VC_INT() { return }
    let d = err_at(f, 345, v)
    f.dg.want.d[d] = TY_INT()
    say_node(f, v)
    say(f, " does not fit into an `int`, only into a `u64`")
    fix(f, d, f.ast.to.d[p], f.ast.to.d[p], 1)
    say(f, ": u64")
    var_bind(f, t, TY_U64())
}
