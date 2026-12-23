// What a failed `assert a == b` says: the values of both sides (4.1). The texts are made on the way to the failure only, by assert_sides of
// std/core/fmt.rush. A side that does something is computed once and kept for the message (g.s.kept)

fn is_comparing(f: Front, n: int) -> bool {
    let op = f.ast.a.d[n]
    return f.ast.k.d[n] == N_BIN() && (op == OP_EQ() || op == OP_NE() || op == OP_LT() || op == OP_LE() || op == OP_GT() || op == OP_GE())
}
// Numbers outside of tests stay a check of the machine: loops are full of them
fn tells_sides(mut f: Front, mut g: Low, c: int) -> bool {
    if g.s.ist.whole == 1 || g.dead == 1 { return false }
    if f.ast.k.d[c] == N_IS() { return sides_shown(f, g, f.ast.a.d[c]) }
    if !is_comparing(f, c) { return false }
    if !sides_shown(f, g, f.ast.b.d[c]) || !sides_shown(f, g, f.ast.c.d[c]) { return false }
    let plain = ty_after(f, g, f.ast.b.d[c]) <= TY_LAST_FIXED() && ty_after(f, g, f.ast.b.d[c]) != TY_STR()
    return !plain || f.de.kind.d[g.s.ist.d.d[g.s.ist.now]] == D_TEST()
}
fn sides_shown(mut f: Front, mut g: Low, e: int) -> bool {
    let ty = ty_after(f, g, e)
    let k = ty_kind(f, ty)
    return ty > TY_NEVER() && k != K_FN() && k != K_DFN() && k != K_PTR() && k != K_MUT() && (row_of_bits(f, g, ty) & LB_CT()) == 0
}

// Side e before the test: its value stays when computing it does something, 0 = it can be computed again
fn side_kept(mut f: Front, mut g: Low, e: int) -> int {
    if quiet(f, g, e) || g.dead == 1 { return 0 }
    let v = mem_snap(f, g, ex(f, g, e), ty_after(f, g, e), e)
    if g.dead == 1 { return 0 }
    ints_push(g.s.kept, e)
    ints_push(g.s.kept, g.s.act)
    ints_push(g.s.kept, v)
    return v
}
// How side e is written, when it is short and more than a constant
fn side_text(mut f: Front, mut g: Low, e: int) -> int {
    let at = f.ast.at.d[e]
    let n = f.ast.to.d[e] - at
    let k = f.ast.k.d[e]
    mut good = n > 0 && n <= 60 && k > N_UNIT() && k != N_ARRAY() && k != N_UN()
    for i in irange(at, at + max2(min2(n, 60), 0)) { if f.src.text.d[i] == 10 { good = false } }
    return text_const(g, f.src.text, at, if good { n } else { 0 })
}

// `assertion failed: assert a == b`, as the other checks say it
fn assert_head(mut f: Front, mut g: Low, c: int) -> int {
    mut b = bytes_new(100)
    put_str(b, "assertion failed")
    let at = f.ast.at.d[c]
    let n = min2(f.ast.to.d[c] - at, 120)
    if n > 0 {
        put_str(b, ": assert ")
        let from = b.n
        put_slice(b, f.src.text.d, at, n)
        for i in irange(from, b.n) { if b.d[i] == 10 { b.n = from - 9 ; break } }
    }
    return text_const(g, b, 0, b.n)
}

// Tests condition c of the assert n and stops with both sides when it does not hold
fn assert_told(mut f: Front, mut g: Low, n: int, c: int, text: int) {
    let mark = g.s.kept.n
    let one = f.ast.k.d[c] == N_IS()
    let a = if one { f.ast.a.d[c] } else { f.ast.b.d[c] }
    let b = if one { a } else { f.ast.c.d[c] }
    let x = side_kept(f, g, a)
    let y = if one { x } else { side_kept(f, g, b) }
    if g.dead == 1 { g.s.kept.n = mark ; return }
    cond_vars(f, g, c)
    let yes = join_open(g, 0)
    let no = join_open(g, 0)
    cond(f, g, c, yes, no)
    join_close(g, no)
    if g.dead == 0 {
        let t = if text == 0 { assert_head(f, g, c) } else { ex(f, g, text) }
        let d = lib_fn(f, g, LF_SIDES())
        if g.dead == 0 && d != 0 {
            let r = cl_open(f, g, d, tl_two(f.ty, ty_after(f, g, a), ty_after(f, g, b)), n)
            cl_val(f, g, r, 0, t, 0, n)
            cl_val(f, g, r, 1, side_text(f, g, a), 0, n)
            cl_val(f, g, r, 2, if x != 0 { x } else { ex(f, g, a) }, 0, n)
            cl_val(f, g, r, 3, if one { text_const(g, f.src.text, 0, 0) } else { side_text(f, g, b) }, 0, n)
            cl_val(f, g, r, 4, if y != 0 { y } else { ex(f, g, b) }, 0, n)
            let said = cl_go(f, g, r, 0 - 1)
            if g.dead == 0 { fail_text(f, g, K_ASSERT(), said, n) }
        }
    }
    g.s.kept.n = mark
    join_close(g, yes)
}
