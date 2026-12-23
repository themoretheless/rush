// The constants of the library, computed once: `rush check --constants` writes their blobs, tools/build_rush.sh puts them into the compiler beside the
// text of the library. They count only for this text and for the machine whose constants std.target names when nobody sets another one.
//
// For each constant: bytes of the entry behind this number, length of its name, the name, number of blobs, the blobs, what they lead to in front
// of them. A blob: size, alignment, number of addresses, for each its offset and the number of a blob of the entry, then its bytes. All numbers
// have eight bytes.

fn kept_name(mut o: Bytes, f: Front, d: int) {
    put_module(o, f, f.ix.mnode.d[f.de.mod.d[d]])
    put(o, 46)
    put_name(o, f.nm, f.de.name.d[d])
}

// Row r, constant d of the library without generic types around it, gets the value that was computed when the compiler was built
fn kept_take(mut f: Front, r: int, d: int) {
    if f.va.kept.n == 0 || f.va.target != 0 || pkg_of(f, d) != 1 || f.de.own.d[d] != 0 { return }
    mut name = bytes_new(64)
    kept_name(name, f, d)
    mut p = 0
    while p + 16 <= f.va.kept.n {
        let to = p + 8 + get_u64(f.va.kept, p)
        let n = get_u64(f.va.kept, p + 8)
        mut same = n == name.n
        if same { for i in irange(0, n) { if f.va.kept.d[p + 16 + i] != name.d[i] { same = false ; break } } }
        if same { kept_blobs(f, r, p + 16 + n) ; return }
        p = to
    }
}
fn kept_blobs(mut f: Front, r: int, p0: int) {
    let count = get_u64(f.va.kept, p0)
    mut p = p0 + 8
    mut own = ints_new(16)
    mut rel = ints_new(16)
    for i in irange(0, count) {
        let size = get_u64(f.va.kept, p)
        let align = get_u64(f.va.kept, p + 8)
        let n = get_u64(f.va.kept, p + 16)
        p += 24
        rel.n = 0
        for j in irange(0, n) {
            ints_push(rel, get_u64(f.va.kept, p))
            ints_push(rel, own.d[get_u64(f.va.kept, p + 8)])
            p += 16
        }
        ints_push(own, kv_blob(f, f.va.kept, p, size, align, rel, 0, n))
        p += size
    }
    f.va.val.d[r] = own.d[own.n - 1]
    f.va.state.d[r] = 2
}

// All constants of the library that take more than a look, as the block that kept_take reads
fn kept_write(mut f: Front, mut o: Bytes) {
    let mark = diags_mark(f)
    mut e = eval_new(f)
    for d in irange(1, f.de.kind.n) {
        if f.de.kind.d[d] == D_CONST() && f.de.own.d[d] == 0 && pkg_of(f, d) == 1 && f.de.state.d[d] >= 4 && !has_flag(f, d, DF_BAD()) {
            let x = dec(f.ast, f.de.node.d[d], R_BODY())
            if x != 0 && !kv_plain(f, x) {
                let before = f.dg.code.n
                let r = kv_const(f, e.g, d, 0)
                if r >= 0 { kv_solve(f, e, r, 0) ; if f.va.state.d[r] == 2 && f.dg.code.n == before { kept_put(f, o, d, f.va.val.d[r]) } }
                // After a failure nothing of this evaluation is used any more
                if f.dg.code.n != before { diags_drop(f, mark) ; e = eval_new(f) }
            }
        }
    }
    diags_drop(f, mark)
}
fn kept_put(mut f: Front, mut o: Bytes, d: int, b0: int) {
    if f.va.tabby.d[b0] != 0 || f.va.soft.d[b0] != 0 { return }
    // All blobs below, by their numbers: what one leads to was made before it
    mut all = ints_new(16)
    ints_push(all, b0)
    mut i = 0
    while i < all.n {
        let b = all.d[i]
        for j in irange(f.va.rel.d[b], f.va.rel.d[b] + f.va.nrel.d[b]) {
            let to = f.va.rels.d[2 * j + 1]
            mut known = false
            for k in irange(0, all.n) { if all.d[k] == to { known = true ; break } }
            if !known { ints_push(all, to) }
        }
        i += 1
        if all.n > 4000 { return }
    }
    for a in irange(1, all.n) {
        let x = all.d[a]
        mut q = a
        while q > 0 {
            if all.d[q - 1] <= x { break }
            all.d[q] = all.d[q - 1]
            q -= 1
        }
        all.d[q] = x
    }
    if all.d[all.n - 1] != b0 { return }
    let start = o.n
    put_u64(o, 0)
    let at = o.n
    put_u64(o, 0)
    kept_name(o, f, d)
    set_u64(o, at, o.n - at - 8)
    put_u64(o, all.n)
    for c in irange(0, all.n) {
        let y = all.d[c]
        put_u64(o, f.va.size.d[y])
        put_u64(o, f.va.align.d[y])
        put_u64(o, f.va.nrel.d[y])
        for z in irange(f.va.rel.d[y], f.va.rel.d[y] + f.va.nrel.d[y]) {
            put_u64(o, f.va.rels.d[2 * z])
            mut no = 0
            while all.d[no] != f.va.rels.d[2 * z + 1] { no += 1 }
            put_u64(o, no)
        }
        put_slice(o, f.va.bytes.d, f.va.at.d[y], f.va.size.d[y])
    }
    set_u64(o, start, o.n - start - 8)
}
