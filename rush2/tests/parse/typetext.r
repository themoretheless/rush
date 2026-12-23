// Types as text: every kind, parentheses where they are needed, the limit of 200 characters
fn said(mut f: Front, mut o: Bytes, ty: int) {
    type_text(f, ty, o)
    put(o, 10)
}

fn declared(mut f: Front, name: str) -> int { return decl_new(f.de, D_STRUCT(), 0, 0, name_of_str(f.nm, name), 0) }

fn main() -> int {
    mut f = front_new()
    mut o = bytes_new(4096)
    let none = declared(f, "None")
    let option = declared(f, "Option")
    let result = declared(f, "Result")
    let error = declared(f, "Error")
    let map = declared(f, "Map")
    ints_fill(f.lang, 16, 0)
    f.lang.d[1] = option
    f.lang.d[2] = result
    f.lang.d[8] = error
    for t in irange(0, 19) { type_text(f, t, o) ; put(o, 32) }
    put(o, 10)
    let run = ty_run(f.ty, TY_INT())
    let mrun = ty_make(f.ty, K_MRUN(), TY_INT(), 0)
    let four = ty_num(f.ty, 4)
    let two = tl_two(f.ty, TY_INT(), run)
    let work = ty_make(f.ty, K_FN(), two, TY_UNIT())
    let give = ty_make(f.ty, K_FN(), tl_one(f.ty, ty_make(f.ty, K_MUT(), run, 0)), run)
    let bad = ty_make(f.ty, K_NOM(), error, 0)
    said(f, o, run)
    said(f, o, mrun)
    said(f, o, ty_make(f.ty, K_ARR(), TY_INT(), four))
    said(f, o, ty_make(f.ty, K_TUPLE(), two, 0))
    said(f, o, ty_make(f.ty, K_DIMS(), tl_two(f.ty, four, ty_var(f.ty, VC_ANY(), 0)), 0))
    said(f, o, work)
    said(f, o, give)
    said(f, o, ty_make(f.ty, K_DFN(), two, give))
    said(f, o, ty_make(f.ty, K_DYN(), ty_make(f.ty, K_TRAIT(), declared(f, "Show"), 0), 0))
    said(f, o, ty_make(f.ty, K_PTR(), run, 0))
    said(f, o, ty_make(f.ty, K_SIMD(), TY_INT(), four))
    said(f, o, ty_make(f.ty, K_META(), run, 0))
    said(f, o, ty_var(f.ty, VC_INT(), 0))
    said(f, o, ty_var(f.ty, VC_FLOAT(), 0))
    // T? and T ! E around things that end in a type of their own
    let some = ty_make(f.ty, K_NOM(), option, tl_one(f.ty, TY_INT()))
    said(f, o, some)
    said(f, o, ty_make(f.ty, K_NOM(), option, tl_one(f.ty, some)))
    said(f, o, ty_make(f.ty, K_NOM(), option, tl_one(f.ty, give)))
    said(f, o, ty_make(f.ty, K_NOM(), option, tl_one(f.ty, mrun)))
    let fails = ty_make(f.ty, K_NOM(), result, tl_two(f.ty, some, bad))
    said(f, o, fails)
    said(f, o, ty_make(f.ty, K_NOM(), option, tl_one(f.ty, fails)))
    said(f, o, ty_make(f.ty, K_NOM(), result, tl_two(f.ty, work, run)))
    said(f, o, ty_make(f.ty, K_FN(), tl_one(f.ty, some), fails))
    said(f, o, ty_make(f.ty, K_NOM(), map, tl_two(f.ty, some, fails)))
    // A type whose text would have 2^60 characters
    mut x = run
    for k in irange(0, 60) { x = ty_make(f.ty, K_TUPLE(), tl_two(f.ty, x, x), 0) }
    said(f, o, x)
    // One that is deep
    for k in irange(0, 900) { x = ty_make(f.ty, K_NOM(), option, tl_one(f.ty, x)) }
    said(f, o, x)
    write_out(1, o)
    return 0
}
