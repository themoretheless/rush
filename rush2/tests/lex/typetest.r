fn main() -> int {
    mut o = bytes_new(256)
    mut t = types_new()
    let p = ty_make(t, K_PAR(), 1, 0)
    let v = ty_var(t, VC_ANY(), 0)
    mut x = p
    mut y = v
    for k in irange(0, 60) {
        x = ty_make(t, K_TUPLE(), tl_two(t, x, x), 0)
        y = ty_make(t, K_TUPLE(), tl_two(t, y, y), 0)
    }
    let a = ty_subst(t, x, tl_one(t, p), tl_one(t, TY_INT()))
    t.vto.d[t.a.d[v]] = TY_INT()
    let b = ty_full(t, y)
    put_str(o, "60 levels: equal ") ; put_int(o, b2i(a == b)) ; put_str(o, " types ") ; put_int(o, t.kind.n) ; put(o, 10)
    // many different types stay apart
    mut last = 0
    for k in irange(0, 300000) { last = ty_make(t, K_NUM(), k * 4294967296 + k, 0) }
    put_str(o, "300000 numbers: ") ; put_int(o, t.kind.n) ; put_str(o, " again ") ; put_int(o, b2i(ty_make(t, K_NUM(), 299999 * 4294967296 + 299999, 0) == last)) ; put(o, 10)
    write_out(1, o)
    return 0
}
