// Lengths in types that have to be computed: [u8; twice(4)], or a constant N = TABLE.len() in [int; N].
//
// Types exist before anything is checked, a function can run only after that. So such a length is noted while types are read (length_later in
// decl_sig.r) and its type stays unknown, which nobody reports. When the check has found no mistake, lens_more computes what was noted; the
// front end then starts again and finds the values by their place in the sources. A length that needs another one waits for a later round.
//
// f.va.lens: place, value. f.va.lack: expression, declaration it stands in. f.va.lenient = 1: the program around the compiler does this.

// A new front end for the same sources, which knows what `old` has computed
fn lens_front(old: Front) -> Front {
    mut f = front_new()
    f.va.lenient = 1
    f.va.strict = old.va.strict
    f.va.target = old.va.target
    for q in irange(0, old.opt.n) { ints_push(f.opt, old.opt.d[q]) }
    put_slice(f.va.kept, old.va.kept.d, 0, old.va.kept.n)
    for i in irange(0, old.va.lens.n) { ints_push(f.va.lens, old.va.lens.d[i]) }
    return f
}

// Computes the lengths that were noted. True: some are known now, read everything again with lens_front
fn lens_more(mut f: Front) -> bool {
    if f.va.lack.n == 0 { return false }
    // That nothing says the type of something can come from an unknown length. Any other mistake is told first
    for z in irange(0, f.dg.errors.n) { if f.dg.code.d[f.dg.errors.d[z]] != 320 { return false } }
    let told = f.dg.errors.n
    // The messages so far stay when nothing can be computed
    let mark = diags_mark(f)
    mut c = check_new(f)
    for i in irange(0, f.va.lack.n / 2) {
        let d = f.va.lack.d[2 * i + 1]
        if !lens_const(f, 2 * i) { check_length(f, c, d, f.va.lack.d[2 * i]) }
    }
    if f.dg.errors.n > told { return false }
    mut e = eval_new(f)
    let had = f.va.lens.n
    mut waits = false
    for j in irange(0, f.va.lack.n / 2) {
        let known = f.va.lens.n
        lens_solve(f, e, f.va.lack.d[2 * j], f.va.lack.d[2 * j + 1])
        if e.g.l.vague == 1 {
            // It has touched an unknown type: neither this value nor any other of this evaluation counts
            f.va.lens.n = known
            for r in irange(0, f.va.state.n) { f.va.state.d[r] = 0 }
            waits = true
            e = eval_new(f)
        }
    }
    if f.va.lens.n > had { diags_drop(f, mark) ; return true }
    // Every length waits for another one
    mut own = !waits
    for k in irange(told, f.dg.errors.n) { if f.dg.code.d[f.dg.errors.d[k]] < 900 { own = true } }
    if !own {
        diags_drop(f, mark)
        let n = f.va.lack.d[0]
        err(f, 522, f.ast.at.d[n], f.ast.to.d[n])
        say(f, "this length needs a type that has a length which is not known before this one")
    }
    return false
}

// Is entry i the value of a constant? The check has read it
fn lens_const(f: Front, i: int) -> bool {
    let d = f.va.lack.d[i + 1]
    if f.de.kind.d[d] != D_CONST() { return false }
    return dec(f.ast, f.de.node.d[d], R_BODY()) == f.va.lack.d[i]
}

fn lens_solve(mut f: Front, mut e: Eval, n: int, d: int) {
    let ty = kv_type(f, d, 0, n)
    if ty == TY_ERR() { return }
    if !is_int_ty(ty) {
        let x = err_at(f, 218, n)
        say(f, "a length is an int, this is ")
        say_ty(f, ty)
        f.dg.got.d[x] = ty
        return
    }
    let r = kv_row(f, d, 0, n, 0, ty)
    kv_solve(f, e, r, 0)
    if f.va.state.d[r] != 2 { return }
    let b = f.va.val.d[r]
    let at = f.va.at.d[b]
    let bits = number_bits(ty)
    mut v = 0
    for i in irange(0, bits / 8) { v = v + (f.va.bytes.d[at + i] << (8 * i)) }
    if is_signed_ty(ty) && bits < 64 { v = (v << (64 - bits)) >> (64 - bits) }
    ints_push(f.va.lens, f.ast.at.d[n])
    ints_push(f.va.lens, v)
}
