// Layout of types made by hand; prints one line for each type
struct Made { t: Ints }

fn mk_decl(mut f: Front, kind: int, name: str, gens: int) -> int {
    let n = node(f.ast, kind, 0, 0)
    f.ast.a.d[n] = rec_new(f.ast, R_SIZE())
    let d = decl_new(f.de, kind, n, 0, name_of_str(f.nm, name), 0)
    info_set(f, d, I_GENS(), gens)
    return d
}

fn mk_par(mut f: Front, i: int) -> int { return ty_make(f.ty, K_PAR(), i, 0) }

// Records of the fields with the types in w, which are taken off
fn mk_fields(mut f: Front, mut w: Ints) -> int {
    let at = f.de.pool.n
    for i in irange(0, w.n) {
        ints_push(f.de.pool, 0)
        ints_push(f.de.pool, w.d[i])
        ints_push(f.de.pool, 0)
        ints_push(f.de.pool, 0)
    }
    w.n = 0
    return at
}

fn mk_struct(mut f: Front, name: str, gens: int, mut w: Ints) -> int {
    let d = mk_decl(f, D_STRUCT(), name, gens)
    let n = w.n
    info_set(f, d, I_FIELDS(), mk_fields(f, w))
    info_set(f, d, I_NFIELDS(), n)
    return d
}

fn mk_enum(mut f: Front, d: int, vars: Ints) {
    // vars: (first field record, number) pairs
    let at = f.de.pool.n
    for v in irange(0, vars.n / 2) {
        ints_push(f.de.pool, 0)
        ints_push(f.de.pool, vars.d[2 * v])
        ints_push(f.de.pool, vars.d[2 * v + 1])
        ints_push(f.de.pool, v)
        ints_push(f.de.pool, 0)
    }
    info_set(f, d, I_FIELDS(), at)
    info_set(f, d, I_NFIELDS(), vars.n / 2)
}

fn nom(mut f: Front, d: int, args: int) -> int { return ty_make(f.ty, K_NOM(), d, args) }
fn opt(mut f: Front, t: int) -> int { return nom(f, lang_of(f, LANG_OPTION()), tl_one(f.ty, t)) }
fn w1(mut w: Ints, a: int) { ints_push(w, a) }
fn w2(mut w: Ints, a: int, b: int) { ints_push(w, a) ; ints_push(w, b) }
fn w3(mut w: Ints, a: int, b: int, c: int) { ints_push(w, a) ; ints_push(w, b) ; ints_push(w, c) }

fn show(mut f: Front, mut l: Lays, mut o: Bytes, name: str, ty: int) {
    let r = lay(f, l, ty)
    put_str(o, name)
    put_str(o, ": kind ") ; put_int(o, l.r.kind.d[r])
    put_str(o, " size ") ; put_int(o, l.r.size.d[r])
    put_str(o, " align ") ; put_int(o, l.r.align.d[r])
    if l.r.mem.d[r] == 1 { put_str(o, " mem") }
    if l.r.bits.d[r] != 0 { put_str(o, " bits ") ; put_int(o, l.r.bits.d[r]) }
    if l.r.mem.d[r] == 0 {
        for i in irange(0, l.r.n.d[r]) {
            let s = l.r.at.d[r] + i
            put_str(o, " [") ; put_int(o, l.so.d[s]) ; put(o, 32)
            if l.st.d[s] == 0 { put_str(o, "ct") } else { put_str(o, mem_name(l.sf.d[s])) ; put(o, 32) ; put_rtype(o, l.st.d[s]) }
            put(o, 93)
        }
    }
    if l.r.nn.d[r] != 0 {
        put_str(o, " unused ") ; put_int(o, l.r.ns.d[r]) ; put(o, 58) ; put_int(o, l.r.nv.d[r]) ; put_str(o, " x") ; put_int(o, l.r.nn.d[r])
    }
    let k = l.r.kind.d[r]
    if k == LK_STRUCT() || k == LK_ARRAY() { show_fields(l, o, l.r.fs.d[r], l.r.nf.d[r]) }
    if k == LK_ENUM() || k == LK_SHARED() || k == LK_NICHE() || k == LK_MENUM() {
        for v in irange(0, l.r.nf.d[r]) {
            let q = l.r.fs.d[r] + v
            put_str(o, " | tag ") ; put_int(o, l.v.tag.d[q])
            show_fields(l, o, l.v.fs.d[q], l.v.nf.d[q])
            if k != LK_MENUM() {
                put_str(o, " map")
                for i in irange(0, l.v.n.d[q]) { put(o, 32) ; put_int(o, l.vmap.d[l.v.map.d[q] + i]) }
            }
        }
    }
    put(o, 10)
}

fn show_fields(l: Lays, mut o: Bytes, first: int, n: int) {
    put_str(o, " fields")
    for i in irange(0, n) {
        put(o, 32)
        put_int(o, l.f.part.d[first + i]) ; put(o, 64) ; put_int(o, l.f.off.d[first + i])
        if l.f.box.d[first + i] == 1 { put(o, 42) }
    }
}

fn main() -> int {
    mut f = front_new()
    mut l = lays_new()
    mut o = bytes_new(4096)
    mut w = ints_new(16)
    mut vs = ints_new(16)
    ints_push(f.lang, 0)
    let t0 = mk_par(f, 0)
    let g1 = tl_one(f.ty, t0)
    // Option<T> { None, Some(T) }
    let od = mk_decl(f, D_ENUM(), "Option", g1)
    w1(w, t0)
    let of1 = mk_fields(f, w)
    w2(vs, 0, 0) ; w2(vs, of1, 1)
    mk_enum(f, od, vs)
    ints_push(f.lang, od)
    ints_push(f.lang, 0)
    show(f, l, o, "int", TY_INT())
    show(f, l, o, "bool", TY_BOOL())
    show(f, l, o, "str", TY_STR())
    show(f, l, o, "int?", opt(f, TY_INT()))
    show(f, l, o, "bool?", opt(f, TY_BOOL()))
    let obb = opt(f, opt(f, TY_BOOL()))
    show(f, l, o, "bool??", obb)
    show(f, l, o, "str?", opt(f, TY_STR()))
    show(f, l, o, "str??", opt(f, opt(f, TY_STR())))
    show(f, l, o, "f32?", opt(f, TY_F32()))
    test_structs(f, l, o)
    test_recursive(f, l, o)
    write_out(1, o)
    return 0
}

fn test_structs(mut f: Front, mut l: Lays, mut o: Bytes) {
    mut w = ints_new(16)
    mut vs = ints_new(16)
    w3(w, TY_U8(), TY_INT(), TY_BOOL())
    let s1 = nom(f, mk_struct(f, "S1", 0, w), 0)
    show(f, l, o, "{u8 int bool}", s1)
    show(f, l, o, "{u8 int bool}?", opt(f, s1))
    w3(w, TY_F32(), TY_F32(), TY_F32())
    let v3 = nom(f, mk_struct(f, "Vec3", 0, w), 0)
    show(f, l, o, "Vec3", v3)
    show(f, l, o, "Vec3?", opt(f, v3))
    w2(w, s1, v3)
    show(f, l, o, "(S1, Vec3)", ty_make(f.ty, K_TUPLE(), tl_two(f.ty, s1, v3), 0))
    w.n = 0
    // Shape { Circle(f32), Box(Vec3), Named(str, int), Empty }
    let sd = mk_decl(f, D_ENUM(), "Shape", 0)
    w1(w, TY_F32())
    let a = mk_fields(f, w)
    w1(w, v3)
    let b = mk_fields(f, w)
    w2(w, TY_STR(), TY_INT())
    let c = mk_fields(f, w)
    w2(vs, a, 1) ; w2(vs, b, 1) ; w2(vs, c, 2) ; w2(vs, 0, 0)
    mk_enum(f, sd, vs)
    vs.n = 0
    let sh = nom(f, sd, 0)
    show(f, l, o, "Shape", sh)
    show(f, l, o, "Shape?", opt(f, sh))
    // Mixed integers share a part
    let md = mk_decl(f, D_ENUM(), "Mix", 0)
    w2(w, TY_U8(), TY_CHAR())
    let ma = mk_fields(f, w)
    w3(w, TY_U8(), TY_INT(), TY_F64())
    let mb = mk_fields(f, w)
    w1(w, TY_BOOL())
    let mc = mk_fields(f, w)
    w2(vs, ma, 2) ; w2(vs, mb, 3) ; w2(vs, mc, 1)
    mk_enum(f, md, vs)
    vs.n = 0
    show(f, l, o, "Mix", nom(f, md, 0))
    let arr = ty_make(f.ty, K_ARR(), TY_F32(), ty_num(f.ty, 5))
    show(f, l, o, "[f32; 5]", arr)
    show(f, l, o, "[f32; 5]?", opt(f, arr))
    w2(w, TY_U8(), arr)
    show(f, l, o, "{u8 [f32; 5]}", nom(f, mk_struct(f, "WithArray", 0, w), 0))
    for i in irange(0, 17) { ints_push(w, TY_U8()) }
    let big = nom(f, mk_struct(f, "Big", 0, w), 0)
    show(f, l, o, "17 x u8", big)
    show(f, l, o, "17 x u8 ?", opt(f, big))
    let fnt = ty_make(f.ty, K_FN(), tl_one(f.ty, TY_INT()), TY_BOOL())
    w3(w, ty_run(f.ty, TY_INT()), TY_INT(), fnt)
    let filt = nom(f, mk_struct(f, "Filter", 0, w), 0)
    show(f, l, o, "Filter", filt)
    show(f, l, o, "Filter?", opt(f, filt))
    show(f, l, o, "()", TY_UNIT())
    show(f, l, o, "()?", opt(f, TY_UNIT()))
}

fn test_recursive(mut f: Front, mut l: Lays, mut o: Bytes) {
    mut w = ints_new(16)
    mut vs = ints_new(16)
    // Expr { Num(f64), Add(Expr, Expr) }
    let ed = mk_decl(f, D_ENUM(), "Expr", 0)
    let et = nom(f, ed, 0)
    w1(w, TY_F64())
    let a = mk_fields(f, w)
    w2(w, et, et)
    let b = mk_fields(f, w)
    w2(vs, a, 1) ; w2(vs, b, 2)
    mk_enum(f, ed, vs)
    vs.n = 0
    show(f, l, o, "Expr", et)
    // Node { value: int, next: Node? }
    let nd = mk_decl(f, D_STRUCT(), "Node", 0)
    let nt = nom(f, nd, 0)
    let no = opt(f, nt)
    w2(w, TY_INT(), no)
    info_set(f, nd, I_FIELDS(), mk_fields(f, w))
    info_set(f, nd, I_NFIELDS(), 2)
    show(f, l, o, "Node?", no)
    show(f, l, o, "Node", nt)
    // Pair<T> { a: T, b: T } and Tree { Leaf(int), Both(Pair<Tree>) }
    let t0 = mk_par(f, 0)
    w2(w, t0, t0)
    let pd = mk_struct(f, "Pair", tl_one(f.ty, t0), w)
    let td = mk_decl(f, D_ENUM(), "Tree", 0)
    let tt = nom(f, td, 0)
    w1(w, TY_INT())
    let ta = mk_fields(f, w)
    w1(w, nom(f, pd, tl_one(f.ty, tt)))
    let tb = mk_fields(f, w)
    w2(vs, ta, 1) ; w2(vs, tb, 1)
    mk_enum(f, td, vs)
    vs.n = 0
    show(f, l, o, "Tree", tt)
    show(f, l, o, "Pair<Tree>", nom(f, pd, tl_one(f.ty, tt)))
    // A { b: B? }, B { a: A?, n: int }
    let ad = mk_decl(f, D_STRUCT(), "A", 0)
    let bd = mk_decl(f, D_STRUCT(), "B", 0)
    w1(w, opt(f, nom(f, bd, 0)))
    info_set(f, ad, I_FIELDS(), mk_fields(f, w))
    info_set(f, ad, I_NFIELDS(), 1)
    w2(w, opt(f, nom(f, ad, 0)), TY_INT())
    info_set(f, bd, I_FIELDS(), mk_fields(f, w))
    info_set(f, bd, I_NFIELDS(), 2)
    show(f, l, o, "A", nom(f, ad, 0))
    show(f, l, o, "B", nom(f, bd, 0))
    // Grows without end: G<T> { next: G<(T, T)>? }
    let gd = mk_decl(f, D_STRUCT(), "G", tl_one(f.ty, t0))
    w1(w, opt(f, nom(f, gd, tl_one(f.ty, ty_make(f.ty, K_TUPLE(), tl_two(f.ty, t0, t0), 0)))))
    info_set(f, gd, I_FIELDS(), mk_fields(f, w))
    info_set(f, gd, I_NFIELDS(), 1)
    let g = nom(f, gd, tl_one(f.ty, TY_INT()))
    lay(f, l, g)
    put_str(o, if l.bad != 0 { "G has no end" } else { "G has an end?" })
    put(o, 10)
}
