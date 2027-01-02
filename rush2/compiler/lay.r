// Layout: the scalars ("parts") a value of a type consists of while it is computed with, and where each one stands in memory.
//
// Part types are fixed: bool, char, i32, u32 are i32 in a register; everything narrower and int, u64, addresses are i64, exact.
// f16 and bf16 are f32. A type with more than LAY_MAX parts or with an array inside lives in memory: its value has one part, the address.
// Types that contain closures exist only while compiling; they have a part for each closure and never live in memory.

fn LAY_MAX() -> int { return 16 }

// Structures whose only field stands behind an address that is the value (low_res.r); box of that field
fn SB_NUMBER() -> int { return 1 }      // Atomic
fn SB_SHARED() -> int { return 2 }      // Mutex: 80 bytes of the runtime stand in front of it
fn SB_ENTRY() -> int { return 3 }       // @resource
fn lay_seal(f: Front, ty: int) -> int {
    if f.ty.kind.d[ty] != K_NOM() { return 0 }
    let d = f.ty.a.d[ty]
    if f.de.kind.d[d] != D_STRUCT() || d == 0 { return 0 }
    if d == lang_of(f, LANG_ATOMIC()) { return SB_NUMBER() }
    if d == lang_of(f, LANG_MUTEX()) { return SB_SHARED() }
    return if has_flag(f, d, DF_RESOURCE()) { SB_ENTRY() } else { 0 }
}

fn LK_PLAIN() -> int { return 0 }       // parts without inner structure
fn LK_STRUCT() -> int { return 1 }      // structure or tuple: rows of fields
fn LK_ENUM() -> int { return 2 }        // part 0 is the tag, the others are shared by the variants
fn LK_NICHE() -> int { return 3 }       // no tag: one variant has content, the others are unused values of one of its parts
fn LK_ARRAY() -> int { return 4 }       // fields: one row, the element
fn LK_MENUM() -> int { return 5 }       // enum in memory: tag at 0, the variants overlap behind it
fn LK_SHARED() -> int { return 6 }      // as LK_ENUM, but several variants have content: their fields have no address of their own

// What a type contains
fn LB_CT() -> int { return 1 }          // closures: known only while compiling
fn LB_VIEW() -> int { return 2 }        // addresses of memory that somebody else owns
fn LB_OWN() -> int { return 4 }         // memory of its own
fn LB_RES() -> int { return 8 }         // resources
fn LB_BOX() -> int { return 16 }        // a part of its own type or group of types, stored behind an address

struct LayRow {
    ty: Ints, kind: Ints, size: Ints, align: Ints,
    n: Ints,                            // parts of a value
    mem: Ints,                          // 1 = lives in memory
    bits: Ints,                         // LB_*
    at: Ints,                           // first of its scalars in so, sf, st; empty when it lives in memory
    fs: Ints, nf: Ints,                 // rows of fields or variants: first, number
    ns: Ints, nv: Ints, nn: Ints        // unused values: which part, the first one, how many (0 = none); LK_MENUM: ns = format of the tag
}
struct LayField { ty: Ints, part: Ints, off: Ints, box: Ints }                   // box: 0 = in its place, 1 = behind an address, SB_* =
struct LayVar { tag: Ints, fs: Ints, nf: Ints, map: Ints, n: Ints, row: Ints }   // map: place in vmap of its n parts; row: see lay_variant

struct Lays {
    row: Ints,                          // type to row; 0 not made, -1 being made
    r: LayRow, f: LayField, v: LayVar,
    so: Ints, sf: Ints, st: Ints,       // scalars: offset, memory format, type of RIR (0 = known while compiling)
    sa: Ints,                           // 1 = not every variant of an enum has it: its bytes may never have been written
    vmap: Ints,                         // part of a variant to part of the enum
    busy: Ints, again: int, bad: int,   // types being made; 1 = start over; type without end or -array with unresolved length
    scc: Ints, head: Ints, sccs: int,   // recursive types: group, 1 = stored behind an address inside its group
    num: Ints, low: Ints, st1: Ints, nums: int,
    w: Ints, t: Ints,
    vague: int                          // 1 = a type was asked for that is not known: nothing that was made can be trusted (consts_len.r)
}

// Room for so many more rows
fn lays_room(mut l: Lays, n: int) {
    ints_room(l.r.ty, n) ; ints_room(l.r.kind, n) ; ints_room(l.r.size, n) ; ints_room(l.r.align, n) ; ints_room(l.r.n, n) ; ints_room(l.r.mem, n)
    ints_room(l.r.bits, n) ; ints_room(l.r.at, n) ; ints_room(l.r.fs, n) ; ints_room(l.r.nf, n) ; ints_room(l.r.ns, n) ; ints_room(l.r.nv, n) ; ints_room(l.r.nn, n)
}

fn lays_new() -> Lays {
    mut l = Lays {
        row: ints_new(1024),
        r: LayRow { ty: ints_new(256), kind: ints_new(256), size: ints_new(256), align: ints_new(256), n: ints_new(256), mem: ints_new(256),
                    bits: ints_new(256), at: ints_new(256), fs: ints_new(256), nf: ints_new(256), ns: ints_new(256), nv: ints_new(256), nn: ints_new(256) },
        f: LayField { ty: ints_new(256), part: ints_new(256), off: ints_new(256), box: ints_new(256) },
        v: LayVar { tag: ints_new(256), fs: ints_new(256), nf: ints_new(256), map: ints_new(256), n: ints_new(256), row: ints_new(256) },
        so: ints_new(1024), sf: ints_new(1024), st: ints_new(1024), sa: ints_new(1024), vmap: ints_new(1024),
        busy: ints_new(64), again: 0, bad: 0,
        scc: ints_new(256), head: ints_new(256), sccs: 0, num: ints_new(256), low: ints_new(256), st1: ints_new(64), nums: 0, vague: 0,
        w: ints_new(256), t: ints_new(64)
    }
    lay_row(l, 0, 0, 0, 1)
    return l
}

// A new row; its scalars and fields are added by the caller
fn lay_row(mut l: Lays, ty: int, kind: int, size: int, align: int) -> int {
    let r = ints_push(l.r.ty, ty)
    ints_push(l.r.kind, kind)
    ints_push(l.r.size, size)
    ints_push(l.r.align, align)
    ints_push(l.r.n, 0)
    ints_push(l.r.mem, 0)
    ints_push(l.r.bits, 0)
    ints_push(l.r.at, l.so.n)
    ints_push(l.r.fs, 0)
    ints_push(l.r.nf, 0)
    ints_push(l.r.ns, 0)
    ints_push(l.r.nv, 0)
    ints_push(l.r.nn, 0)
    return r
}

fn lay_scalar(mut l: Lays, r: int, off: int, fmt: int, rty: int) {
    ints_push(l.so, off)
    ints_push(l.sf, fmt)
    ints_push(l.st, rty)
    ints_push(l.sa, 0)
    l.r.n.d[r] += 1
}

fn lay_field(mut l: Lays, ty: int, part: int, off: int, box: int) -> int {
    ints_push(l.f.ty, ty)
    ints_push(l.f.part, part)
    ints_push(l.f.off, off)
    return ints_push(l.f.box, box)
}

fn lay_unused(mut l: Lays, r: int, part: int, first: int, many: int) {
    l.r.ns.d[r] = part
    l.r.nv.d[r] = first
    l.r.nn.d[r] = many
}

fn fmt_size(fmt: int) -> int {
    if fmt <= M_I8() { return 1 }
    if fmt <= M_I16() || fmt == M_F16() || fmt == M_BF16() { return 2 }
    if fmt <= M_I32() || fmt == M_F32() { return 4 }
    if fmt == M_V() { return 16 }
    return 8
}

fn lay_up(x: int, a: int) -> int { return (x + a - 1) & (0 - a) }

// ---- types without fields ----------------------------------------------------------------------
fn num_fmt(ty: int) -> int {
    if ty == TY_BOOL() || ty == TY_U8() { return M_U8() }
    if ty == TY_I8() { return M_I8() }
    if ty == TY_I16() { return M_I16() }
    if ty == TY_U16() { return M_U16() }
    if ty == TY_I32() { return M_I32() }
    if ty == TY_U32() || ty == TY_CHAR() { return M_U32() }
    if ty == TY_F16() { return M_F16() }
    if ty == TY_BF16() { return M_BF16() }
    if ty == TY_F32() { return M_F32() }
    if ty == TY_F64() { return M_F64() }
    return M_I64()
}

fn num_rty(ty: int) -> int {
    if ty == TY_BOOL() || ty == TY_CHAR() || ty == TY_I32() || ty == TY_U32() { return T_I32() }
    if ty == TY_F64() { return T_F64() }
    if ty == TY_F16() || ty == TY_BF16() || ty == TY_F32() { return T_F32() }
    return T_I64()
}

fn lay_fixed(mut l: Lays, ty: int) -> int {
    if ty <= TY_NEVER() { return lay_row(l, ty, LK_PLAIN(), 0, 1) }
    if ty == TY_STR() {
        let s = lay_pair(l, ty)
        l.r.bits.d[s] = LB_VIEW()
        return s
    }
    let size = fmt_size(num_fmt(ty))
    let r = lay_row(l, ty, LK_PLAIN(), size, size)
    lay_scalar(l, r, 0, num_fmt(ty), num_rty(ty))
    if ty == TY_BOOL() { lay_unused(l, r, 0, 2, 254) }
    if ty == TY_CHAR() { lay_unused(l, r, 0, 1114112, 1 << 20) }
    if ty == TY_REGION() { lay_unused(l, r, 0, 0, 1) }
    return r
}

// Two addresses or an address and a length; an address is never 0
fn lay_pair(mut l: Lays, ty: int) -> int {
    let r = lay_row(l, ty, LK_PLAIN(), 16, 8)
    lay_scalar(l, r, 0, M_I64(), T_I64())
    lay_scalar(l, r, 8, M_I64(), T_I64())
    lay_unused(l, r, 0, 0, 1)
    return r
}

fn lay_ct(mut l: Lays, ty: int) -> int {
    let r = lay_row(l, ty, LK_PLAIN(), 0, 1)
    lay_scalar(l, r, 0, 0, 0)
    l.r.bits.d[r] = LB_CT()
    return r
}

fn lay_ptr(mut l: Lays, ty: int) -> int {
    let r = lay_row(l, ty, LK_PLAIN(), 8, 8)
    lay_scalar(l, r, 0, M_I64(), T_I64())
    lay_unused(l, r, 0, 0, 1)
    l.r.bits.d[r] = LB_OWN()
    return r
}

fn lay_simd(mut f: Front, mut l: Lays, ty: int) -> int {
    let bytes = fmt_size(num_fmt(ty_head(f.ty, f.ty.a.d[ty]))) * f.ty.a.d[ty_head(f.ty, f.ty.b.d[ty])]
    let r = lay_row(l, ty, LK_PLAIN(), lay_up(bytes, 16), 16)
    mut i = 0
    while i < bytes {
        lay_scalar(l, r, i, M_V(), T_V())
        i += 16
    }
    return r
}

// ---- the layout of a type ---------------------------------------------------------------------------
// The type must be concrete: no unknowns, no parameters
fn lay(mut f: Front, mut l: Lays, ty: int) -> int {
    if ty < l.row.n {
        if l.row.d[ty] > 0 { return l.row.d[ty] }
    }
    if l.busy.n > 0 { return lay_make(f, l, ty) }
    let w = l.w.n
    mut r = lay_make(f, l, ty)
    mut tries = 0
    while l.again == 1 && tries < 100 {
        // A cycle was found and the types that go behind an address are known now
        l.again = 0
        for i in irange(0, l.busy.n) { l.row.d[l.busy.d[i]] = 0 }
        l.busy.n = 0
        l.w.n = w
        r = lay_make(f, l, ty)
        tries += 1
    }
    return r
}

fn lay_make(mut f: Front, mut l: Lays, ty: int) -> int {
    while l.row.n <= ty { ints_push(l.row, 0) }
    if l.row.d[ty] > 0 { return l.row.d[ty] }
    if l.again == 1 { return 0 }
    if l.row.d[ty] < 0 {
        cycle_find(f, l, ty)
        l.again = 1
        return 0
    }
    if l.busy.n > 400 {
        l.bad = ty
        return 0
    }
    if ty == TY_ERR() { l.vague = 1 }
    l.row.d[ty] = 0 - 1
    ints_push(l.busy, ty)
    let k = f.ty.kind.d[ty]
    mut r = 0
    if k == K_FIXED() { r = lay_fixed(l, ty) }
    else if k == K_RUN() || k == K_MRUN() || k == K_DFN() || k == K_DYN() {
        r = lay_pair(l, ty)
        l.r.bits.d[r] = if k == K_RUN() || k == K_MRUN() { LB_VIEW() } else { LB_OWN() }
    }
    else if k == K_FN() || k == K_ITEM() || k == K_META() { r = lay_ct(l, ty) }
    else if k == K_PTR() || k == K_MUT() { r = lay_ptr(l, ty) }
    else if k == K_SIMD() { r = lay_simd(f, l, ty) }
    else if k == K_ARR() { r = lay_array(f, l, ty) }
    else if k == K_TUPLE() {
        let w = l.w.n
        let list = f.ty.a.d[ty]
        for i in irange(0, tl_len(f.ty, list)) { ints_push(l.w, tl_at(f.ty, list, i)) }
        r = lay_struct(f, l, ty, w, 0)
    }
    else if k == K_NOM() { r = lay_nominal(f, l, ty) }
    else { r = lay_row(l, ty, LK_PLAIN(), 0, 1) }
    if l.again == 1 { return 0 }
    ints_pop(l.busy)
    l.row.d[ty] = r
    return r
}

// The types of the fields of a record FI_*, with the arguments of the type in place of its parameters
fn push_fields(mut f: Front, mut o: Ints, recs: int, n: int, ty: int) {
    let d = f.ty.a.d[ty]
    let gens = info(f, d, I_GENS())
    for i in irange(0, n) { ints_push(o, ty_subst(f.ty, f.de.pool.d[recs + i * FI_SIZE() + FI_TYPE()], gens, f.ty.b.d[ty])) }
}

fn lay_nominal(mut f: Front, mut l: Lays, ty: int) -> int {
    let d = f.ty.a.d[ty]
    sig(f, d)
    if f.de.kind.d[d] == D_ENUM() { return lay_enum(f, l, ty) }
    let w = l.w.n
    push_fields(f, l.w, info(f, d, I_FIELDS()), info(f, d, I_NFIELDS()), ty)
    if d == lang_of(f, LANG_PARTIAL()) { push_partial(f, l.w, ty) }
    let keep = if dec_has(f.ast, f.de.node.d[d], RF_LAYOUT_C()) { 1 } else { 0 }
    return lay_struct(f, l, ty, w, keep)
}

// Is a value of type `to` inside a value of type `from` stored behind an address?
fn lay_boxed(l: Lays, from: int, to: int) -> bool {
    if from >= l.scc.n || to >= l.scc.n { return false }
    return l.scc.d[from] != 0 && l.scc.d[from] == l.scc.d[to] && l.head.d[to] == 1
}

fn lay_array(mut f: Front, mut l: Lays, ty: int) -> int {
    let elem = ty_head(f.ty, f.ty.a.d[ty])
    let box = b2i(lay_boxed(l, ty, elem))
    let e = if box == 1 { 0 } else { lay_make(f, l, elem) }
    // K_RANK and K_PAR store type and parameter identifiers where
    // K_NUM stores a length. Never let an identifier become a byte count.
    let length = ty_head(f.ty, f.ty.b.d[ty])
    let known = f.ty.kind.d[length] == K_NUM() && f.ty.a.d[length] >= 0
    if !known { l.vague = 1 ; if l.bad == 0 { l.bad = 0 - ty } }
    let n = if known { f.ty.a.d[length] } else { 0 }
    let r = lay_row(l, ty, LK_ARRAY(), if box == 1 { 8 * n } else { l.r.size.d[e] * n }, if box == 1 { 8 } else { l.r.align.d[e] })
    l.r.fs.d[r] = lay_field(l, elem, 0, 0, box)
    l.r.nf.d[r] = 1
    l.r.mem.d[r] = 1
    l.r.n.d[r] = 1
    l.r.bits.d[r] = if box == 1 { LB_OWN() + LB_BOX() } else { l.r.bits.d[e] }
    return r
}

// Bytes and alignment of field i of the types that stand in w
fn fld_size(l: Lays, row: int, box: int) -> int { if box != 0 { return 8 } ; return l.r.size.d[row] }
fn fld_align(l: Lays, row: int, box: int) -> int { if box != 0 { return 8 } ; return l.r.align.d[row] }

// Rows of the fields l.w[w..], which are taken off. The offsets are those inside a structure of its own;
// answers in l.t: bytes used, alignment, parts, bits, 1 = something inside lives in memory
fn lay_fields(mut f: Front, mut l: Lays, ty: int, w: int, keep: int) -> int {
    let n = l.w.n - w
    let first = l.f.ty.n
    let seal = lay_seal(f, ty)
    // Layouts of the fields first: they use the same tables
    for i in irange(0, n) {
        let t = ty_head(f.ty, l.w.d[w + i])
        l.w.d[w + i] = t
        if seal == 0 && !lay_boxed(l, ty, t) { lay_make(f, l, t) }
        if l.again == 1 { return first }
    }
    let base = l.f.ty.n
    mut parts = 0
    mut bits = 0
    mut mem = 0
    for i in irange(0, n) {
        let t = l.w.d[w + i]
        let box = if seal != 0 { seal } else { b2i(lay_boxed(l, ty, t)) }
        lay_field(l, t, parts, 0, box)
        if box != 0 {
            parts += 1
            bits = bor(bits, if seal != 0 { LB_RES() } else { LB_OWN() + LB_BOX() })
        } else {
            let r = l.row.d[t]
            parts += l.r.n.d[r]
            bits = bor(bits, l.r.bits.d[r])
            if l.r.mem.d[r] == 1 { mem = 1 }
        }
    }
    l.w.n = w
    mut off = 0
    mut align = 1
    mut a = 16
    while a >= 1 {
        for i in irange(0, n) {
            let r = l.row.d[l.f.ty.d[base + i]]
            let box = l.f.box.d[base + i]
            let fa = fld_align(l, r, box)
            if keep == 1 && a == 16 || keep == 0 && fa == a {
                off = lay_up(off, fa)
                l.f.off.d[base + i] = off
                off += fld_size(l, r, box)
                align = max2(align, fa)
            }
        }
        a = a / 2
    }
    l.t.n = 0
    ints_push(l.t, off)
    ints_push(l.t, align)
    ints_push(l.t, parts)
    ints_push(l.t, bits)
    ints_push(l.t, mem)
    return base
}

// Appends the scalars of n fields from row `first` on to row r, moved by `off`
fn lay_flat(mut l: Lays, r: int, first: int, n: int, off: int) {
    for i in irange(0, n) {
        let at = off + l.f.off.d[first + i]
        if l.f.box.d[first + i] != 0 {
            lay_scalar(l, r, at, M_I64(), T_I64())
        } else {
            let q = l.row.d[l.f.ty.d[first + i]]
            if l.r.mem.d[q] == 1 {
                lay_scalar(l, r, at, M_I64(), T_I64())
            } else {
                for j in irange(0, l.r.n.d[q]) {
                    let s = l.r.at.d[q] + j
                    lay_scalar(l, r, at + l.so.d[s], l.sf.d[s], l.st.d[s])
                    l.sa.d[l.sa.n - 1] = l.sa.d[s]
                }
            }
        }
    }
}

// The best unused values among the fields: their place goes to row r
fn lay_find_unused(mut l: Lays, r: int, first: int, n: int) {
    for i in irange(0, n) {
        let p = l.f.part.d[first + i]
        if l.f.box.d[first + i] != 0 {
            if l.r.nn.d[r] == 0 { lay_unused(l, r, p, 0, 1) }
        } else {
            let q = l.row.d[l.f.ty.d[first + i]]
            if l.r.mem.d[q] == 0 && l.r.nn.d[q] > l.r.nn.d[r] { lay_unused(l, r, p + l.r.ns.d[q], l.r.nv.d[q], l.r.nn.d[q]) }
        }
    }
}

fn lay_struct(mut f: Front, mut l: Lays, ty: int, w: int, keep: int) -> int {
    let n = l.w.n - w
    let first = lay_fields(f, l, ty, w, keep)
    if l.again == 1 { return 0 }
    let used = l.t.d[0]
    let align = l.t.d[1]
    let parts = l.t.d[2]
    let bits = l.t.d[3]
    let mem = l.t.d[4]
    let r = lay_row(l, ty, LK_STRUCT(), lay_up(used, align), align)
    l.r.fs.d[r] = first
    l.r.nf.d[r] = n
    l.r.bits.d[r] = bits
    if (bits & LB_CT()) == 0 && (mem == 1 || parts > LAY_MAX()) {
        l.r.mem.d[r] = 1
        l.r.n.d[r] = 1
        return r
    }
    lay_flat(l, r, first, n, 0)
    lay_find_unused(l, r, first, n)
    return r
}

// ---- enums ----------------------------------------------------------------------------------------------
fn var_rec(f: Front, d: int, v: int) -> int { return info(f, d, I_FIELDS()) + v * VI_SIZE() }

// The format of a tag that holds the numbers lo..hi
fn tag_fmt(lo: int, hi: int) -> int {
    if lo >= 0 {
        if hi < 256 { return M_U8() }
        if hi < 65536 { return M_U16() }
        if hi < 4294967296 { return M_U32() }
        return M_I64()
    }
    if lo >= 0 - 128 && hi < 128 { return M_I8() }
    if lo >= 0 - 32768 && hi < 32768 { return M_I16() }
    if lo >= 0 - 2147483648 && hi < 2147483648 { return M_I32() }
    return M_I64()
}

fn lay_enum(mut f: Front, mut l: Lays, ty: int) -> int {
    let d = f.ty.a.d[ty]
    let nvar = info(f, d, I_NFIELDS())
    // Rows of the fields of all variants
    let mark = l.w.n
    for v in irange(0, nvar) {
        let rec = var_rec(f, d, v)
        let w = l.w.n
        push_fields(f, l.w, f.de.pool.d[rec + VI_FIELDS()], f.de.pool.d[rec + VI_NFIELDS()], ty)
        let nfld = l.w.n - w
        let first = lay_fields(f, l, ty, w, 0)
        if l.again == 1 { return 0 }
        ints_push(l.w, first)
        ints_push(l.w, nfld)
        for i in irange(0, 5) { ints_push(l.w, l.t.d[i]) }
    }
    let vs = l.v.tag.n
    mut lo = 0
    mut hi = 0
    mut parts = 0
    mut bits = 0
    mut mem = 0
    mut full = 0                        // variants with content
    mut last = 0
    for v in irange(0, nvar) {
        let q = mark + v * 7
        let number = f.de.pool.d[var_rec(f, d, v) + VI_NUMBER()]
        lo = min2(lo, number)
        hi = max2(hi, number)
        ints_push(l.v.tag, number)
        ints_push(l.v.fs, l.w.d[q])
        ints_push(l.v.nf, l.w.d[q + 1])
        ints_push(l.v.map, 0)
        ints_push(l.v.row, 0)
        ints_push(l.v.n, l.w.d[q + 4])
        bits = bor(bits, l.w.d[q + 5])
        if l.w.d[q + 6] == 1 { mem = 1 }
        if l.w.d[q + 4] > 0 {
            full += 1
            last = v
        }
        parts = max2(parts, l.w.d[q + 4])
    }
    let r = lay_row(l, ty, LK_ENUM(), 0, 1)
    l.r.fs.d[r] = vs
    l.r.nf.d[r] = nvar
    l.r.bits.d[r] = bits
    let fmt = tag_fmt(lo, hi)
    if (bits & LB_CT()) == 0 && (mem == 1 || parts >= LAY_MAX()) { lay_overlap(l, r, mark, fmt) }
    else if full == 0 { lay_tag_only(l, r, fmt, hi) }
    else if full == 1 { lay_one_full(l, r, mark, fmt, hi, last) }
    else { lay_shared(l, r, fmt, hi) }
    if (bits & LB_CT()) == 0 && l.r.n.d[r] > LAY_MAX() {
        l.so.n = l.r.at.d[r]
        l.sf.n = l.so.n
        l.st.n = l.so.n
        l.sa.n = l.so.n
        lay_overlap(l, r, mark, fmt)
    }
    l.w.n = mark
    return r
}

fn lay_tag_only(mut l: Lays, r: int, fmt: int, hi: int) {
    lay_scalar(l, r, 0, fmt, T_I64())
    let size = fmt_size(fmt)
    l.r.size.d[r] = size
    l.r.align.d[r] = size
    if fmt == M_U8() && hi < 255 { lay_unused(l, r, 0, hi + 1, 255 - hi) }
    if fmt == M_U16() && hi < 65535 { lay_unused(l, r, 0, hi + 1, 65535 - hi) }
}

// The variants overlap behind the tag; everything lives in memory
fn lay_overlap(mut l: Lays, r: int, mark: int, fmt: int) {
    let nvar = l.r.nf.d[r]
    mut align = fmt_size(fmt)
    mut size = 0
    for v in irange(0, nvar) { align = max2(align, l.w.d[mark + v * 7 + 3]) }
    let from = lay_up(fmt_size(fmt), align)
    for v in irange(0, nvar) {
        let q = mark + v * 7
        size = max2(size, l.w.d[q + 2])
        for i in irange(0, l.w.d[q + 1]) { l.f.off.d[l.w.d[q] + i] += from }
    }
    l.r.kind.d[r] = LK_MENUM()
    l.r.size.d[r] = lay_up(from + size, align)
    l.r.align.d[r] = align
    l.r.mem.d[r] = 1
    l.r.n.d[r] = 1
    l.r.ns.d[r] = fmt                   // format of the tag
    l.r.nn.d[r] = 0
}

// One variant has content: it keeps the layout of a structure, so its fields are places like all others
fn lay_one_full(mut l: Lays, r: int, mark: int, fmt: int, hi: int, v: int) {
    let q = mark + v * 7
    let vr = l.r.fs.d[r] + v
    let nvar = l.r.nf.d[r]
    let first = l.w.d[q]
    let nfld = l.w.d[q + 1]
    let align = l.w.d[q + 3]
    lay_find_unused(l, r, first, nfld)
    let spare = l.r.nn.d[r]
    l.v.map.d[vr] = l.vmap.n
    if spare >= nvar - 1 {
        l.r.kind.d[r] = LK_NICHE()
        l.r.size.d[r] = lay_up(l.w.d[q + 2], align)
        l.r.align.d[r] = align
        lay_flat(l, r, first, nfld, 0)
        lay_some(l, r, l.r.ns.d[r])
        for i in irange(0, l.v.n.d[vr]) { ints_push(l.vmap, i) }
        // The empty variants take the unused values in their order; `tag` is that value
        mut value = l.r.nv.d[r]
        for u in irange(0, nvar) {
            if u != v {
                l.v.tag.d[l.r.fs.d[r] + u] = value
                value += 1
            }
        }
        l.r.nv.d[r] = value
        l.r.nn.d[r] = spare - (nvar - 1)
        return
    }
    let ts = fmt_size(fmt)
    let from = lay_up(ts, align)
    l.r.nn.d[r] = 0
    lay_scalar(l, r, 0, fmt, T_I64())
    lay_flat(l, r, first, nfld, from)
    lay_some(l, r, 0)
    for i in irange(0, nfld) { l.f.off.d[first + i] += from }
    for i in irange(0, l.v.n.d[vr]) { ints_push(l.vmap, i + 1) }
    let al = max2(align, ts)
    l.r.size.d[r] = lay_up(from + l.w.d[q + 2], al)
    l.r.align.d[r] = al
    if fmt == M_U8() && hi < 255 { lay_unused(l, r, 0, hi + 1, 255 - hi) }
}

// Every variant has part `sure`, the others belong to some of them
fn lay_some(mut l: Lays, r: int, sure: int) { for i in irange(0, l.r.n.d[r]) { if i != sure { l.sa.d[l.r.at.d[r] + i] = 1 } } }

// Several variants with content: position by position inside a class of registers they use the same parts
fn lay_shared(mut l: Lays, r: int, fmt: int, hi: int) {
    l.r.kind.d[r] = LK_SHARED()
    let nvar = l.r.nf.d[r]
    let base = l.r.at.d[r]
    lay_scalar(l, r, 0, fmt, T_I64())
    for v in irange(0, nvar) {
        let vr = l.r.fs.d[r] + v
        // Scalars of this variant alone, in a row that is thrown away
        let tmp = lay_row(l, 0, 0, 0, 1)
        lay_flat(l, tmp, l.v.fs.d[vr], l.v.nf.d[vr], 0)
        let from = l.r.at.d[tmp]
        l.v.map.d[vr] = l.vmap.n
        for i in irange(0, l.v.n.d[vr]) { ints_push(l.vmap, 0) }
        lay_match(l, r, vr, from)
        lay_row_drop(l, tmp, base + l.r.n.d[r])
    }
    lay_places(l, r)
    lay_some(l, r, 0)
    if fmt == M_U8() && hi < 255 { lay_unused(l, r, 0, hi + 1, 255 - hi) }
}

fn lay_row_drop(mut l: Lays, r: int, scalars: int) {
    l.r.ty.n = r ; l.r.kind.n = r ; l.r.size.n = r ; l.r.align.n = r ; l.r.n.n = r ; l.r.mem.n = r ; l.r.bits.n = r
    l.r.at.n = r ; l.r.fs.n = r ; l.r.nf.n = r ; l.r.ns.n = r ; l.r.nv.n = r ; l.r.nn.n = r
    l.so.n = scalars
    l.sf.n = scalars
    l.st.n = scalars
    l.sa.n = scalars
}

fn part_class(rty: int) -> int { if rty == T_I32() { return T_I64() } ; return rty }

// Gives each scalar of a variant (from `from` on) a part of the enum: the next one of its class, a new one when there is none left.
// New parts are collected behind the scalars of the variant and moved down at the end
fn lay_match(mut l: Lays, r: int, vr: int, from: int) {
    let base = l.r.at.d[r]
    let n = l.v.n.d[vr]
    let have = l.r.n.d[r]
    mut more = 0
    l.t.n = 0
    for c in irange(0, 6) { ints_push(l.t, 1) }     // next part to look at in each class
    for i in irange(0, n) {
        let rty = l.st.d[from + i]
        let c = part_class(rty)
        let fm = l.sf.d[from + i]
        mut p = l.t.d[c]
        while p < have && part_class(l.st.d[base + p]) != c { p += 1 }
        if p < have {
            // Two sorts of integers in one part: the full width holds both
            if l.sf.d[base + p] != fm || l.st.d[base + p] != rty {
                if c == T_I64() {
                    l.sf.d[base + p] = M_I64()
                    l.st.d[base + p] = T_I64()
                } else if c == T_F32() {
                    l.sf.d[base + p] = M_F32()
                }
            }
            l.t.d[c] = p + 1
        } else {
            p = have + more
            more += 1
            l.t.d[c] = have
            ints_push(l.so, 0)
            ints_push(l.sf, fm)
            ints_push(l.st, rty)
            ints_push(l.sa, 0)
        }
        l.vmap.d[l.v.map.d[vr] + i] = p
    }
    for i in irange(0, more) {
        l.sf.d[base + have + i] = l.sf.d[from + n + i]
        l.st.d[base + have + i] = l.st.d[from + n + i]
        l.so.d[base + have + i] = 0
    }
    l.r.n.d[r] = have + more
}

// Offsets of the parts of an enum: the widest first
fn lay_places(mut l: Lays, r: int) {
    let base = l.r.at.d[r]
    mut off = 0
    mut align = 1
    mut size = 16
    while size >= 1 {
        for i in irange(0, l.r.n.d[r]) {
            if l.st.d[base + i] != 0 && fmt_size(l.sf.d[base + i]) == size {
                l.so.d[base + i] = off
                off += size
                align = max2(align, size)
            }
        }
        size = size / 2
    }
    l.r.size.d[r] = lay_up(off, align)
    l.r.align.d[r] = align
}

// The content of variant v of enum r as a structure of its own, for the moment when the variant is known.
// Of an enum in memory: the same memory, with the offsets of this variant
fn lay_variant(mut l: Lays, r: int, v: int) -> int {
    let vr = l.r.fs.d[r] + v
    if l.v.row.d[vr] != 0 { return l.v.row.d[vr] }
    // Its type: 0 - number of the fields of the variants before this one
    mut before = 0
    for u in irange(0, v) { before += l.v.nf.d[l.r.fs.d[r] + u] }
    let q = lay_row(l, 0 - before, LK_STRUCT(), l.r.size.d[r], l.r.align.d[r])
    l.r.fs.d[q] = l.v.fs.d[vr]
    l.r.nf.d[q] = l.v.nf.d[vr]
    l.r.bits.d[q] = l.r.bits.d[r]
    if l.r.mem.d[r] == 1 {
        l.r.mem.d[q] = 1
        l.r.n.d[q] = 1
    } else { lay_flat(l, q, l.v.fs.d[vr], l.v.nf.d[vr], 0) }
    l.v.row.d[vr] = q
    return q
}

// ---- types that contain themselves ----------------------------------------------------------------------------
// The types that stand inside a type without an address in between
fn push_inner(mut f: Front, mut o: Ints, ty: int) {
    let k = f.ty.kind.d[ty]
    if k == K_ARR() { ints_push(o, ty_head(f.ty, f.ty.a.d[ty])) }
    if k == K_TUPLE() {
        for i in irange(0, tl_len(f.ty, f.ty.a.d[ty])) { ints_push(o, ty_head(f.ty, tl_at(f.ty, f.ty.a.d[ty], i))) }
    }
    if k != K_NOM() { return }
    let d = f.ty.a.d[ty]
    sig(f, d)
    if f.de.kind.d[d] == D_ENUM() {
        for v in irange(0, info(f, d, I_NFIELDS())) {
            let rec = var_rec(f, d, v)
            push_fields(f, o, f.de.pool.d[rec + VI_FIELDS()], f.de.pool.d[rec + VI_NFIELDS()], ty)
        }
    } else {
        push_fields(f, o, info(f, d, I_FIELDS()), info(f, d, I_NFIELDS()), ty)
        if d == lang_of(f, LANG_PARTIAL()) { push_partial(f, o, ty) }
    }
}

// Partial<T> has fields that nobody has written: after the number of the variant one bit for each part, then all parts of T,
// of an enum those of all its variants
fn push_partial(mut f: Front, mut o: Ints, ty: int) {
    let t = ty_head(f.ty, tl_at(f.ty, f.ty.b.d[ty], 0))
    let from = o.n
    let k = f.ty.kind.d[t]
    if k == K_TUPLE() || k == K_NOM() { push_inner(f, o, t) }
    let n = o.n - from
    let words = partial_words(n)
    for i in irange(0, words) { ints_push(o, 0) }
    mut j = n
    while j > 0 {
        j -= 1
        o.d[from + words + j] = o.d[from + j]
    }
    for w in irange(0, words) { o.d[from + w] = TY_U64() }
}
fn partial_words(n: int) -> int { return (n + 63) / 64 }

// Groups of types that contain each other (Tarjan), found from ty on
fn cycle_find(mut f: Front, mut l: Lays, ty: int) {
    ints_fill(l.num, f.ty.kind.n, 0)
    ints_fill(l.low, f.ty.kind.n, 0)
    while l.scc.n < f.ty.kind.n {
        ints_push(l.scc, 0)
        ints_push(l.head, 0)
    }
    l.nums = 0
    l.st1.n = 0
    cycle_visit(f, l, ty, 0)
}

fn cycle_room(mut l: Lays, ty: int) {
    while l.num.n <= ty {
        ints_push(l.num, 0)
        ints_push(l.low, 0)
    }
    while l.scc.n <= ty {
        ints_push(l.scc, 0)
        ints_push(l.head, 0)
    }
}

fn cycle_visit(mut f: Front, mut l: Lays, ty: int, depth: int) {
    cycle_room(l, ty)
    if depth > 400 { return }
    l.nums += 1
    l.num.d[ty] = l.nums
    l.low.d[ty] = l.nums
    let from = l.st1.n
    ints_push(l.st1, ty)
    let w = l.w.n
    push_inner(f, l.w, ty)
    let to = l.w.n
    mut selfish = false
    for i in irange(w, to) {
        let x = ty_head(f.ty, l.w.d[i])
        cycle_room(l, x)
        if x == ty { selfish = true }
        if l.num.d[x] == 0 {
            cycle_visit(f, l, x, depth + 1)
            l.low.d[ty] = min2(l.low.d[ty], l.low.d[x])
        } else if l.num.d[x] > 0 {
            l.low.d[ty] = min2(l.low.d[ty], l.num.d[x])
        }
    }
    l.w.n = w
    if l.low.d[ty] != l.num.d[ty] { return }
    if l.st1.n - from > 1 || selfish {
        if l.scc.d[ty] == 0 {
            l.sccs += 1
            for i in irange(from, l.st1.n) { l.scc.d[l.st1.d[i]] = l.sccs }
            cycle_heads(f, l, from, false)
            if cycle_open(f, l, from) { cycle_heads(f, l, from, true) }
        }
    }
    for i in irange(from, l.st1.n) { l.num.d[l.st1.d[i]] = 0 - 1 }
    l.st1.n = from
}

// Which types of a group (st1[from..]) go behind an address: declared ones, except options and results. Those that have
// another type of the group as an argument (Pair<Tree>) only when `every` is set
fn cycle_heads(mut f: Front, mut l: Lays, from: int, every: bool) {
    for i in irange(from, l.st1.n) {
        let t = l.st1.d[i]
        mut h = 0
        if f.ty.kind.d[t] == K_NOM() {
            let d = f.ty.a.d[t]
            h = b2i(d != lang_of(f, LANG_OPTION()) && d != lang_of(f, LANG_RESULT()))
            let args = f.ty.b.d[t]
            for j in irange(0, tl_len(f.ty, args)) {
                if !every && ty_mentions(f, l, tl_at(f.ty, args, j), l.scc.d[t], 0) { h = 0 }
            }
        }
        l.head.d[t] = h
    }
}

// Does a type mention a member of the group?
fn ty_mentions(f: Front, l: Lays, ty: int, group: int, depth: int) -> bool {
    if ty < l.scc.n && l.scc.d[ty] == group { return true }
    if depth > 50 { return false }
    let k = f.ty.kind.d[ty]
    let a = f.ty.a.d[ty]
    let b = f.ty.b.d[ty]
    if k == K_FIXED() || k == K_NUM() || k == K_PAR() || k == K_VAR() { return false }
    if k == K_TUPLE() || k == K_FN() || k == K_DFN() {
        for i in irange(0, tl_len(f.ty, a)) { if ty_mentions(f, l, tl_at(f.ty, a, i), group, depth + 1) { return true } }
        return k != K_TUPLE() && ty_mentions(f, l, b, group, depth + 1)
    }
    if k == K_ITEM() { return false }
    if k == K_NOM() || k == K_TRAIT() {
        for i in irange(0, tl_len(f.ty, b)) { if ty_mentions(f, l, tl_at(f.ty, b, i), group, depth + 1) { return true } }
        return false
    }
    if k == K_DIMS() { return false }
    return ty_mentions(f, l, a, group, depth + 1)
}

// Is there still a cycle that no address breaks? Types are removed as long as nothing inside them is left
fn cycle_open(mut f: Front, mut l: Lays, from: int) -> bool {
    let n = l.st1.n - from
    mut left = n
    mut again = true
    let w = l.w.n
    for i in irange(0, n) { l.num.d[l.st1.d[from + i]] = 0 - 2 }    // -2 = not removed yet
    while again && left > 0 {
        again = false
        for i in irange(0, n) {
            let t = l.st1.d[from + i]
            if l.num.d[t] == 0 - 2 {
                l.w.n = w
                push_inner(f, l.w, t)
                mut free = true
                for j in irange(w, l.w.n) {
                    let x = ty_head(f.ty, l.w.d[j])
                    if l.num.d[x] == 0 - 2 && !lay_boxed(l, t, x) { free = false }
                }
                if free {
                    l.num.d[t] = 0 - 1
                    left -= 1
                    again = true
                }
            }
        }
    }
    l.w.n = w
    return left > 0
}
