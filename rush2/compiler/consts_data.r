// Values as data: a value in the memory of the interpreter becomes a blob (struct Values of prog.r).
//
// Only bytes that mean something are copied; gaps, parts that a variant does not have and capacities are zero, so equal values have equal bytes, and
// equal blobs exist once. What has to be copied for a type is a small program (`plan`), made when its first value is met. Memory behind an address
// becomes an object of its own; objects are handled one after the other, so a long chain of them needs no recursion.

struct Copier {
    plan: Ints, of: Ints,               // rows of four numbers, PL_*; type to the first row of its program + 1
    line: int,                          // the first row of the program that no jump can lead behind
    solid: Ints,                        // by type: 1 = all its bytes mean something and none is an address, 2 = not so
    sl: Ints,                           // scratch: offset and format of each part of a value
    ob: Ints, now: int,                 // objects, OB_SIZE numbers each; the one that is filled
    tmp: Bytes, rel: Ints,              // their bytes; pairs offset, object it leads to
    bad: int                            // 1 = an address leads to nothing, 2 = too large, 3 = a kind of value nobody can copy
}
fn copier_new() -> Copier {
    return Copier { plan: ints_new(64), of: ints_new(64), line: 0, solid: ints_new(64), sl: ints_new(64), ob: ints_new(64), now: 0, tmp: bytes_new(1024), rel: ints_new(64), bad: 0 }
}

fn PL_END() -> int { return 0 }
fn PL_COPY() -> int { return 1 }        // a = offset, b = bytes
fn PL_RUN() -> int { return 2 }         // a = offset of an address, b = offset of the number of elements there, c = their type
fn PL_BOX() -> int { return 3 }         // a = offset of the address of one value, b = 1, 2: a cell (as in objects), c = its type
fn PL_TAG() -> int { return 4 }         // a = offset, b = bytes of a number, c = how many rows PL_WAY follow; no way fits: the row behind them
fn PL_WAY() -> int { return 5 }         // a = value, b = row
fn PL_GO() -> int { return 6 }          // a = row
fn PL_MANY() -> int { return 7 }        // a = offset, b = number, c = type of elements
fn PL_BAD() -> int { return 8 }
fn PL_DYN() -> int { return 10 }        // a = offset of the address of a table, b = offset of that of the data
fn PL_SLOTS() -> int { return 9 }       // storage of a map: a = offset of its address, b = offset of the number of elements, c = their type;
                                        // the next row: a = offset of the tags, whose upper bit marks used places, 0 = the first ones are used, b = of how many,
                                        // c = 1: there is room for half of the number

// An object: type and number of its elements, address in the interpreter, start in tmp, first pair of rel, number of pairs, its blob,
// 0 = a constant, 1 = a cell of a static, 2 = one with room for the runtime in front of the value (CELL_FRONT), 3 = memory that the content
// of a Mutex refers to: whoever holds the lock may write there; which elements mean something: 0 = all, above 0 = those with a tag at this
// address, below 0 = the first -x - 1
fn OB_SIZE() -> int { return 9 }
fn CELL_FRONT() -> int { return 80 }

fn MOST_VALUE() -> int { return 67108864 }      // bytes of one value
fn MOST_VALUES() -> int { return 268435456 }    // of all together

// ---- what has to be copied ----------------------------------------------------------------------------------------------------------------------
fn pl_row(mut e: Eval, op: int, a: int, b: int, c: int) -> int {
    let at = ints_push(e.c.plan, op) / 4
    ints_push(e.c.plan, a)
    ints_push(e.c.plan, b)
    ints_push(e.c.plan, c)
    return at
}

// Bytes [a, a + n), together with those in front of them when these are copied by the row before
fn pl_copy(mut e: Eval, a: int, n: int) {
    let last = e.c.plan.n / 4 - 1
    if last >= e.c.line {
        if e.c.plan.d[4 * last] == PL_COPY() && e.c.plan.d[4 * last + 1] + e.c.plan.d[4 * last + 2] == a { e.c.plan.d[4 * last + 2] += n ; return }
    }
    if n > 0 { pl_row(e, PL_COPY(), a, n, 0) }
}

// The program that copies values of type ty
fn kv_plan(mut f: Front, mut e: Eval, ty: int) -> int {
    upto(e.c.of, ty + 1)
    if e.c.of.d[ty] != 0 { return e.c.of.d[ty] - 1 }
    // Types of elements and of what stands behind addresses are only named, so no other program begins before this one ends
    let s = e.c.plan.n / 4
    e.c.line = s
    kv_at(f, e, ty, 0)
    pl_row(e, PL_END(), 0, 0, 0)
    e.c.of.d[ty] = s + 1
    return s
}

fn kv_solid(mut f: Front, mut e: Eval, ty: int) -> bool {
    upto(e.c.solid, ty + 1)
    if e.c.solid.d[ty] == 0 {
        // A type that contains itself does so through an address
        e.c.solid.d[ty] = 2
        if kv_solid_look(f, e, ty) { e.c.solid.d[ty] = 1 }
    }
    return e.c.solid.d[ty] == 1
}
fn kv_solid_look(mut f: Front, mut e: Eval, ty: int) -> bool {
    let k = f.ty.kind.d[ty]
    let r = row(f, e.g, ty)
    let kind = e.g.l.r.kind.d[r]
    let size = e.g.l.r.size.d[r]
    if k == K_ARR() { return kv_solid(f, e, ty_head(f.ty, f.ty.a.d[ty])) }
    if ty == TY_STR() || ty == TY_REGION() { return false }
    if k != K_FIXED() && k != K_TUPLE() && k != K_NOM() && k != K_SIMD() { return false }
    mut sum = 0
    if kind == LK_PLAIN() || kind == LK_ENUM() && !holds_values(e.g, r) {
        for i in irange(0, lay_parts(e.g, r)) { sum += fmt_size(e.g.l.sf.d[e.g.l.r.at.d[r] + i]) }
        return sum == size
    }
    if kind != LK_STRUCT() { return false }
    for j in irange(0, e.g.l.r.nf.d[r]) {
        let fld = e.g.l.r.fs.d[r] + j
        let t = e.g.l.f.ty.d[fld]
        if e.g.l.f.box.d[fld] != 0 { return false }
        if !kv_solid(f, e, t) { return false }
        sum += row_of_size(f, e.g, t)
    }
    return sum == size
}

// A value of type ty that stands `off` bytes behind the beginning
fn kv_at(mut f: Front, mut e: Eval, ty: int, off: int) {
    let r = row(f, e.g, ty)
    if kv_solid(f, e, ty) { pl_copy(e, off, e.g.l.r.size.d[r]) ; return }
    if e.g.l.r.mem.d[r] == 1 {
        let kind = e.g.l.r.kind.d[r]
        if of_lang(f, ty, LANG_MAP()) { kv_map(f, e, r, 0, off) }
        else if kind == LK_ARRAY() { pl_row(e, PL_MANY(), off, f.ty.a.d[ty_head(f.ty, f.ty.b.d[ty])], ty_head(f.ty, f.ty.a.d[ty])) }
        else if kind == LK_STRUCT() { kv_members(f, e, r, off) }
        else if kind == LK_MENUM() { kv_enum(f, e, r, 0, off) }
        else { pl_row(e, PL_BAD(), 0, 0, 0) }
        return
    }
    let sl = e.c.sl.n
    for i in irange(0, lay_parts(e.g, r)) {
        let s = e.g.l.r.at.d[r] + i
        ints_push(e.c.sl, off + e.g.l.so.d[s])
        ints_push(e.c.sl, e.g.l.sf.d[s])
    }
    kv_parts(f, e, ty, r, sl)
    e.c.sl.n = sl
}

// The fields of a structure in memory, or of a variant of an enum there
fn kv_members(mut f: Front, mut e: Eval, r: int, off: int) {
    for i in irange(0, e.g.l.r.nf.d[r]) {
        let fld = e.g.l.r.fs.d[r] + i
        if e.g.l.f.box.d[fld] != 0 { pl_row(e, PL_BOX(), off + e.g.l.f.off.d[fld], kv_cell(f, e.g, r, fld), e.g.l.f.ty.d[fld]) }
        else { kv_at(f, e, e.g.l.f.ty.d[fld], off + e.g.l.f.off.d[fld]) }
    }
}

// The content of a Mutex or an Atomic is a cell, which tasks change; other parts behind an address belong to the constant
fn kv_cell(f: Front, g: Low, r: int, fld: int) -> int {
    let ty = g.l.r.ty.d[r]
    if g.l.f.box.d[fld] == 2 { return 2 }
    if ty <= 0 { return 0 }
    return b2i(of_lang(f, ty, LANG_ATOMIC()) || of_lang(f, ty, LANG_MUTEX()))
}

// A value whose parts stand where e.c.sl tells from place sl on: one after the other, or spread over the parts that the variants of an enum share
fn kv_parts(mut f: Front, mut e: Eval, ty: int, r: int, sl: int) {
    let k = f.ty.kind.d[ty]
    let kind = e.g.l.r.kind.d[r]
    if ty == TY_STR() || k == K_RUN() || k == K_MRUN() || of_lang(f, ty, LANG_LIST()) || of_lang(f, ty, LANG_STRING()) {
        // The capacity stays 0: this memory is nobody's
        pl_copy(e, e.c.sl.d[sl + 2], 8)
        pl_row(e, PL_RUN(), e.c.sl.d[sl], e.c.sl.d[sl + 2], run_elem(f, ty))
        return
    }
    if k == K_DFN() || k == K_DYN() { pl_row(e, PL_DYN(), e.c.sl.d[sl], e.c.sl.d[sl + 2], 0) ; return }
    if kind == LK_PLAIN() {
        if k != K_FIXED() && k != K_SIMD() && lay_parts(e.g, r) > 0 || ty == TY_REGION() { pl_row(e, PL_BAD(), 0, 0, 0) ; return }
        for i in irange(0, lay_parts(e.g, r)) { pl_copy(e, e.c.sl.d[sl + 2 * i], fmt_size(e.c.sl.d[sl + 2 * i + 1])) }
        return
    }
    if kind == LK_STRUCT() {
        if of_lang(f, ty, LANG_MAP()) { kv_map(f, e, r, sl, 0 - 1) ; return }
        if has_raw(f, e.g, ty) { pl_row(e, PL_BAD(), 0, 0, 0) ; return }
        kv_fields(f, e, r, sl)
        return
    }
    kv_enum(f, e, r, sl, 0)
}
// A map (std/core/map.rush): entries and back have room for size / 2 elements, of which the first `used` were written; marks are `size` numbers.
// off < 0: its parts are those at sl
fn kv_map(mut f: Front, mut e: Eval, r: int, sl: int, off: int) {
    for i in irange(0, e.g.l.r.nf.d[r]) {
        let t = e.g.l.f.ty.d[e.g.l.r.fs.d[r] + i]
        let at = kv_map_at(e, r, sl, off, i)
        if i < 3 {
            pl_row(e, PL_SLOTS(), at, kv_map_at(e, r, sl, off, 3), ty_head(f.ty, f.ty.a.d[t]))
            pl_row(e, PL_SLOTS(), 0 - 1, kv_map_at(e, r, sl, off, if i == 2 { 3 } else { 5 }), b2i(i < 2))
        } else if i + 1 < e.g.l.r.nf.d[r] {
            // The last field stays 0: this storage came from no region
            pl_copy(e, at, row_of_size(f, e.g, t))
        }
    }
}
fn kv_map_at(e: Eval, r: int, sl: int, off: int, i: int) -> int {
    let fld = e.g.l.r.fs.d[r] + i
    return if off >= 0 { off + e.g.l.f.off.d[fld] } else { e.c.sl.d[sl + 2 * e.g.l.f.part.d[fld]] }
}

fn kv_fields(mut f: Front, mut e: Eval, r: int, sl: int) {
    for i in irange(0, e.g.l.r.nf.d[r]) {
        let fld = e.g.l.r.fs.d[r] + i
        let t = e.g.l.f.ty.d[fld]
        let at = sl + 2 * e.g.l.f.part.d[fld]
        if e.g.l.f.box.d[fld] != 0 { pl_row(e, PL_BOX(), e.c.sl.d[at], kv_cell(f, e.g, r, fld), t) } else { kv_parts(f, e, t, row(f, e.g, t), at) }
    }
}

// An enum: its number, then what the variant with this number has. In memory it begins at `off`, otherwise its parts are those at sl
fn kv_enum(mut f: Front, mut e: Eval, r: int, sl: int, off: int) {
    let kind = e.g.l.r.kind.d[r]
    let nv = e.g.l.r.nf.d[r]
    let tag = if kind == LK_NICHE() { 2 * e.g.l.r.ns.d[r] } else { 0 }
    let at = if kind == LK_MENUM() { off } else { e.c.sl.d[sl + tag] }
    let n = fmt_size(if kind == LK_MENUM() { e.g.l.r.ns.d[r] } else { e.c.sl.d[sl + tag + 1] })
    if kind != LK_NICHE() { pl_copy(e, at, n) }
    mut many = 0
    for u in irange(0, nv) { if kv_way(e.g, r, u) { many += 1 } }
    let head = pl_row(e, PL_TAG(), at, n, many)
    for w in irange(0, many) { pl_row(e, PL_WAY(), 0, 0, 0) }
    e.c.line = e.c.plan.n / 4
    if kind == LK_NICHE() { kv_content(f, e, r, nichefull(e.g, r), sl, off) }
    pl_row(e, PL_GO(), 0, 0, 0)
    mut way = 4 * head + 4
    for v in irange(0, nv) {
        if kv_way(e.g, r, v) {
            e.c.line = e.c.plan.n / 4
            e.c.plan.d[way + 1] = e.g.l.v.tag.d[e.g.l.r.fs.d[r] + v]
            e.c.plan.d[way + 2] = e.c.line
            way += 4
            if kind == LK_NICHE() { pl_copy(e, at, n) } else { kv_content(f, e, r, v, sl, off) }
            pl_row(e, PL_GO(), 0, 0, 0)
        }
    }
    // Jumps to the end; those of enums inside have their rows already
    e.c.line = e.c.plan.n / 4
    for j in irange(head, e.c.line) { if e.c.plan.d[4 * j] == PL_GO() && e.c.plan.d[4 * j + 1] == 0 { e.c.plan.d[4 * j + 1] = e.c.line } }
}
// Does variant v need a way of its own: one with content, or one that is an unused value of a part
fn kv_way(mut g: Low, r: int, v: int) -> bool {
    let kind = g.l.r.kind.d[r]
    if kind == LK_NICHE() { return v != nichefull(g, r) }
    if kind == LK_MENUM() { return g.l.v.nf.d[g.l.r.fs.d[r] + v] > 0 }
    return g.l.v.n.d[g.l.r.fs.d[r] + v] > 0
}
fn kv_content(mut f: Front, mut e: Eval, r: int, v: int, sl: int, off: int) {
    let vrow = lay_variant(e.g.l, r, v)
    if e.g.l.r.kind.d[r] == LK_MENUM() { kv_members(f, e, vrow, off) ; return }
    let map = e.g.l.v.map.d[e.g.l.r.fs.d[r] + v]
    let to = e.c.sl.n
    for i in irange(0, e.g.l.r.n.d[vrow]) {
        let p = sl + 2 * e.g.l.vmap.d[map + i]
        ints_push(e.c.sl, e.c.sl.d[p])
        ints_push(e.c.sl, e.c.sl.d[p + 1])
    }
    kv_fields(f, e, vrow, to)
    e.c.sl.n = to
}

// ---- copying ------------------------------------------------------------------------------------------------------------------------------------------
// The value at address p of the interpreter becomes that of row r
fn kv_take(mut f: Front, mut e: Eval, r: int, p: int) {
    e.c.ob.n = 0
    e.c.tmp.n = 0
    e.c.rel.n = 0
    e.c.bad = 0
    kv_object(f, e, f.va.ty.d[r], 1, p, 0)
    mut i = 0
    while i < e.c.ob.n && e.c.bad == 0 {
        kv_fill(f, e, i)
        i += OB_SIZE()
    }
    // Whatever an object leads to has a higher number
    i = e.c.ob.n - OB_SIZE()
    while i >= 0 && e.c.bad == 0 {
        let first = e.c.ob.d[i + 4]
        let n = e.c.ob.d[i + 5]
        mut tabby = 0
        for j in irange(first, first + n) {
            let to = e.c.rel.d[2 * j + 1]
            if to >= TAB_BASE() { tabby = 1 } else {
                e.c.rel.d[2 * j + 1] = e.c.ob.d[to + 6]
                if f.va.tabby.d[e.c.ob.d[to + 6]] == 1 { tabby = 1 }
            }
        }
        let ty = e.c.ob.d[i]
        let w = row(f, e.g, ty)
        let soft = e.c.ob.d[i + 7]
        let size = ob_bytes(soft, e.c.ob.d[i + 1] * e.g.l.r.size.d[w])
        let align = if soft != 0 || e.c.ob.d[i + 8] != 0 { 16 } else if size >= 16 && ty != TY_U8() { max2(16, e.g.l.r.align.d[w]) } else { e.g.l.r.align.d[w] }
        if f.va.bytes.n + size > MOST_VALUES() { e.c.bad = 2 } else { e.c.ob.d[i + 6] = if soft == 0 { kv_blob(f, e.c.tmp, e.c.ob.d[i + 3], size, align, e.c.rel, first, n) } else { kv_blob_new(f, e.c.tmp, e.c.ob.d[i + 3], size, align, e.c.rel, first, n) } }
        if e.c.bad == 0 { f.va.tabby.d[e.c.ob.d[i + 6]] = tabby }
        // The program changes a cell, so it is never the same as another one
        if soft != 0 && e.c.bad == 0 { f.va.soft.d[e.c.ob.d[i + 6]] = 1 }
        i -= OB_SIZE()
    }
    if e.c.bad == 4 {
        // A constant with a closure in it is computed where it is used
        let d = f.va.d.d[r]
        if f.de.kind.d[d] == D_CONST() { if dec(f.ast, f.de.node.d[d], R_BODY()) == f.va.node.d[r] { f.va.state.d[r] = 4 ; return } }
    }
    if e.c.bad != 0 {
        f.va.state.d[r] = 3
        kv_uncopied(f, e, r)
        return
    }
    f.va.val.d[r] = e.c.ob.d[6]
    f.va.state.d[r] = 2
}

// Bytes of an object whose values take n. A register of 8 bytes can always be read from a cell
fn ob_bytes(soft: int, n: int) -> int { return if soft == 0 || soft == 3 { n } else if soft == 1 { max2(n, 8) } else { CELL_FRONT() + n } }
fn ob_front(soft: int) -> int { return if soft == 2 { CELL_FRONT() } else { 0 } }

// n values of type ty at address p of the interpreter: the new object
fn kv_object(mut f: Front, mut e: Eval, ty: int, n: int, p: int, soft: int) -> int {
    let size = row_of_size(f, e.g, ty)
    while (e.c.tmp.n & 7) != 0 { put(e.c.tmp, 0) }
    let at = e.c.tmp.n
    if n < 0 { e.c.bad = 1 } else if n > MOST_VALUE() / max2(size, 1) { e.c.bad = 2 } else if at + n * size > MOST_VALUE() { e.c.bad = 2 }
    if e.c.bad != 0 { return 0 }
    let all = ob_bytes(soft, n * size)
    bytes_room(e.c.tmp, all)
    e.c.tmp.n = at + all
    if soft != 0 || !kv_solid(f, e, ty) {
        mut i = at
        while i < e.c.tmp.n {
            e.c.tmp.d[i] = 0
            i += 1
        }
    }
    ints_push(e.c.ob, ty)
    ints_push(e.c.ob, n)
    ints_push(e.c.ob, p)
    ints_push(e.c.ob, at)
    ints_push(e.c.ob, 0)
    ints_push(e.c.ob, 0)
    ints_push(e.c.ob, 0)
    ints_push(e.c.ob, soft)
    return ints_push(e.c.ob, 0) - 8
}

// What the object that is filled refers to: a program may write what the content of a Mutex refers to
fn kv_below(e: Eval) -> int { return if e.c.ob.d[e.c.now + 7] >= 2 { 3 } else { 0 } }

fn kv_fill(mut f: Front, mut e: Eval, i: int) {
    e.c.now = i
    let ty = e.c.ob.d[i]
    let n = e.c.ob.d[i + 1]
    let p = e.c.ob.d[i + 2]
    let at = e.c.ob.d[i + 3]
    let size = row_of_size(f, e.g, ty)
    let first = e.c.rel.n / 2
    // What the runtime keeps in front of a value begins as 0
    let front = ob_front(e.c.ob.d[i + 7])
    let some = e.c.ob.d[i + 8]
    if some != 0 { kv_some(f, e, i, some) }
    else if n * size > 0 {
        if kv_solid(f, e, ty) { kv_bytes(e, p + front, at + front, n * size) } else {
            let s = kv_plan(f, e, ty)
            mut k = 0
            while k < n && e.c.bad == 0 {
                kv_play(f, e, s, p + front + k * size, at, front + k * size)
                k += 1
            }
        }
    }
    e.c.ob.d[i + 4] = first
    e.c.ob.d[i + 5] = e.c.rel.n / 2 - first
    kv_sort(e.c.rel, first)
}

// Only the elements of object i that mean something; the others are 0
fn kv_some(mut f: Front, mut e: Eval, i: int, some: int) {
    let ty = e.c.ob.d[i]
    let p = e.c.ob.d[i + 2]
    let at = e.c.ob.d[i + 3]
    let size = row_of_size(f, e.g, ty)
    let solid = kv_solid(f, e, ty)
    let s = if solid { 0 } else { kv_plan(f, e, ty) }
    for z in irange(at, at + e.c.ob.d[i + 1] * size) { e.c.tmp.d[z] = 0 }
    for k in irange(0, e.c.ob.d[i + 1]) {
        let used = if some > 0 { kv_word(e, some + k, 1) >= 128 } else { k < 0 - some - 1 }
        if used && e.c.bad == 0 { if solid { kv_bytes(e, p + k * size, at + k * size, size) } else { kv_play(f, e, s, p + k * size, at, k * size) } }
    }
}

// Pairs from number `first` on by their offsets. They are nearly in order: only the parts of one value may stand otherwise
fn kv_sort(mut rel: Ints, first: int) {
    for i in irange(first + 1, rel.n / 2) {
        let a = rel.d[2 * i]
        let b = rel.d[2 * i + 1]
        mut j = i
        while j > first {
            if rel.d[2 * j - 2] <= a { break }
            rel.d[2 * j] = rel.d[2 * j - 2]
            rel.d[2 * j + 1] = rel.d[2 * j - 1]
            j -= 1
        }
        rel.d[2 * j] = a
        rel.d[2 * j + 1] = b
    }
}

// The program s for the value at address p, which goes `off` bytes behind the beginning of the object at `at`
fn kv_play(mut f: Front, mut e: Eval, s: int, p: int, at: int, off: int) {
    mut i = s
    while e.c.bad == 0 {
        let op = e.c.plan.d[4 * i]
        let a = e.c.plan.d[4 * i + 1]
        let b = e.c.plan.d[4 * i + 2]
        let c = e.c.plan.d[4 * i + 3]
        i += 1
        if op == PL_COPY() { kv_bytes(e, p + a, at + off + a, b) }
        else if op == PL_RUN() || op == PL_BOX() {
            let n = if op == PL_BOX() { 1 } else { kv_word(e, p + b, 8) }
            // Nothing is there: the address of empty containers
            if n * row_of_size(f, e.g, c) == 0 && !(op == PL_BOX() && b != 0) { set_u64(e.c.tmp, at + off + a, 16) }
            else {
                let o = kv_object(f, e, c, n, kv_word(e, p + a, 8), if op == PL_BOX() && b != 0 { b } else { kv_below(e) })
                ints_push(e.c.rel, off + a)
                ints_push(e.c.rel, o)
            }
        }
        else if op == PL_DYN() { kv_play_dyn(f, e, p + a, p + b, off + a, off + b) }
        else if op == PL_SLOTS() {
            let many = kv_word(e, p + b, 8) >> e.c.plan.d[4 * i + 3]
            let guide = e.c.plan.d[4 * i + 1]
            let count = kv_word(e, p + e.c.plan.d[4 * i + 2], 8)
            i += 1
            if many == 0 { set_u64(e.c.tmp, at + off + a, 16) }
            else {
                let o2 = kv_object(f, e, c, many, kv_word(e, p + a, 8), kv_below(e))
                ints_push(e.c.rel, off + a)
                ints_push(e.c.rel, o2)
                if e.c.bad == 0 { e.c.ob.d[o2 + 8] = if guide >= 0 { kv_word(e, p + guide, 8) } else { 0 - count - 1 } }
            }
        }
        else if op == PL_TAG() {
            let x = kv_word(e, p + a, b)
            let from = i
            i = from + c
            for w in irange(from, from + c) { if e.c.plan.d[4 * w + 1] == x { i = e.c.plan.d[4 * w + 2] ; break } }
        }
        else if op == PL_GO() { i = a }
        else if op == PL_MANY() {
            let size = row_of_size(f, e.g, c)
            let s2 = kv_plan(f, e, c)
            mut k = 0
            while k < b && e.c.bad == 0 {
                kv_play(f, e, s2, p + a + k * size, at, off + a + k * size)
                k += 1
            }
        }
        else if op == PL_END() { return }
        else { e.c.bad = 3 }
    }
}

// The number in n bytes at address p
fn kv_word(mut e: Eval, p: int, n: int) -> int {
    let q = vm_find(e.vm.mem, p, n, false)
    if q < 0 { e.c.bad = 1 ; return 0 }
    return vm_read(e.vm.mem, q, n)
}
fn kv_bytes(mut e: Eval, p: int, to: int, n: int) {
    let q = vm_find(e.vm.mem, p, n, false)
    if q < 0 { e.c.bad = 1 ; return }
    mut i = 0
    while i + 8 <= n {
        set_u64(e.c.tmp, to + i, vm_read(e.vm.mem, q + i, 8))
        i += 8
    }
    if i == n { return }
    mut x = vm_read(e.vm.mem, q + i, n - i)
    while i < n {
        e.c.tmp.d[to + i] = x & 255
        x = x >> 8
        i += 1
    }
}

// ---- equal blobs exist once ----------------------------------------------------------------------------------------------------------------------------
// The blob with bytes [at, at + size) of b and n pairs of `rel` from pair `first` on, whose second numbers are blobs
fn kv_blob(mut f: Front, b: Bytes, at: int, size: int, align: int, rel: Ints, first: int, n: int) -> int {
    // Of a large one the ends tell enough: what stands in the table is compared in full
    let part = min2(size, 32768)
    mut h = hash_bytes(b.d, at, part, 48271)
    if size > part { h = m31(h * 40503 + hash_bytes(b.d, at + size - part, part, 48271)) }
    for i in irange(first, first + n) { h = m31(h * 16807 + rel.d[2 * i] * 31 + rel.d[2 * i + 1]) }
    h = m31(h * 16807 + size * 64 + align)
    if f.va.at.n * 2 >= f.va.same.n { kv_same_grow(f) }
    let mask = f.va.same.n - 1
    mut p = (h ^ (h >> 11)) & mask
    while f.va.same.d[p] != 0 {
        let x = f.va.same.d[p] - 1
        if f.va.hash.d[x] == h && f.va.size.d[x] == size && f.va.align.d[x] == align && f.va.nrel.d[x] == n { if kv_equal(f, x, b, at, rel, first) { return x } }
        p = (p + 1) & mask
    }
    let made = kv_blob_new(f, b, at, size, align, rel, first, n)
    f.va.hash.d[made] = h
    f.va.same.d[p] = made + 1
    return made
}

fn kv_blob_new(mut f: Front, b: Bytes, at: int, size: int, align: int, rel: Ints, first: int, n: int) -> int {
    ints_push(f.va.at, f.va.bytes.n)
    ints_push(f.va.size, size)
    ints_push(f.va.align, align)
    ints_push(f.va.rel, f.va.rels.n / 2)
    ints_push(f.va.nrel, n)
    for j in irange(2 * first, 2 * (first + n)) { ints_push(f.va.rels, rel.d[j]) }
    put_slice(f.va.bytes, b.d, at, size)
    ints_push(f.va.soft, 0)
    ints_push(f.va.tabby, 0)
    return ints_push(f.va.hash, 0)
}

fn kv_equal(f: Front, x: int, b: Bytes, at: int, rel: Ints, first: int) -> bool {
    let from = f.va.at.d[x]
    mut i = 0
    while i < f.va.size.d[x] {
        if f.va.bytes.d[from + i] != b.d[at + i] { return false }
        i += 1
    }
    i = 0
    while i < 2 * f.va.nrel.d[x] {
        if f.va.rels.d[2 * f.va.rel.d[x] + i] != rel.d[2 * first + i] { return false }
        i += 1
    }
    return true
}

fn kv_same_grow(mut f: Front) {
    let n = max2(64, f.va.same.n * 2)
    ints_fill(f.va.same, n, 0)
    for x in irange(0, f.va.at.n) {
        if f.va.soft.d[x] == 0 {
            let h = f.va.hash.d[x]
            mut p = (h ^ (h >> 11)) & (n - 1)
            while f.va.same.d[p] != 0 { p = (p + 1) & (n - 1) }
            f.va.same.d[p] = x + 1
        }
    }
}
