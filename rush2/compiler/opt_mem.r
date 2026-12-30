// Memory of the frame becomes values, dead stores go.
//
// A slot whose address stays inside the function and is only used at constant offsets
// falls apart into cells: groups of bytes that some access takes together. A cell of up
// to 8 bytes is an integer (or the float everybody agrees on), one of up to 16 a vector.
// Loads of a part cut it out, stores of a part put it in, whatever the formats are.

struct Promo {
    root: Ints, off: Ints,              // value: slot + 1 it points into, and where
    base: Ints,                         // slot: start of its bytes in join and cell, -1 = cannot be promoted
    join: Ints,                         // byte: 1 = an access covers it together with the next one
    cell: Ints,                         // byte: number of the cell
    start: Ints, size: Ints, ty: Ints,  // cell: first byte in its slot, bytes, type of the value (0 = stays in memory)
    seen: Ints,                         // cell: kinds of accesses, see AK_
    across: Ints,                       // cell: 1 = some block reads it before writing it
    defs: Ints, dnext: Ints, dblk: Ints, // cell to the list of blocks that write it
    of: Ints,                           // access or phi: cell + 1
    cur: Ints, undo: Ints, marks: Ints, // renaming: value of each cell now, and how to go back
    df: Ints, fnext: Ints, fto: Ints,   // position to the list of blocks where its dominance ends
    undef: Ints                         // type to the undefined value of the function
}

fn promo_new() -> Promo {
    return Promo {
        root: ints_new(4096), off: ints_new(4096), base: ints_new(4096), join: ints_new(1024), cell: ints_new(1024),
        start: ints_new(256), size: ints_new(256), ty: ints_new(256), seen: ints_new(256), across: ints_new(256),
        defs: ints_new(256), dnext: ints_new(1024), dblk: ints_new(1024), of: ints_new(4096),
        cur: ints_new(256), undo: ints_new(1024), marks: ints_new(256),
        df: ints_new(256), fnext: ints_new(1024), fto: ints_new(1024), undef: ints_new(8)
    }
}

// Kinds of accesses of a cell
fn AK_I32() -> int { return 1 }         // integer format, value in an i32
fn AK_I64() -> int { return 2 }
fn AK_F32() -> int { return 4 }
fn AK_F64() -> int { return 8 }
fn AK_V() -> int { return 16 }
fn AK_HALF() -> int { return 32 }       // f16, bf16: the register holds another number than memory
fn AK_PART() -> int { return 64 }       // not all bytes of the cell
fn AK_ODD() -> int { return 128 }       // not at a multiple of its size

// A new instruction in front of `at`, not simplified and not numbered
fn put_in(mut m: Ir, at: int, op: int, ty: int, a: int, b: int, x: int, k: int) -> int {
    let v = ins_free(m, op, ty, a, b, 0 - 1, x, k)
    ins_link_before(m, v, at)
    return v
}
fn put_number(mut m: Ir, at: int, ty: int, x: int) -> int { return put_in(m, at, O_CONST(), ty, 0 - 1, 0 - 1, norm(ty, x), 0) }

// ---- which slots -------------------------------------------------------------------------------
// Offset of an access from the start of its slot, or -1 when it is not constant or outside
fn mr_place(m: Ir, o: Opt, v: int, size: int) -> int {
    let base = m.ins.a[v]
    mut at = o.pr.off.d[base] + m.ins.x[v]
    let i = m.ins.b[v]
    if i >= 0 {
        if !is_constant(m, i) { return 0 - 1 }
        at += m.ins.x[i] << ((m.ins.k[v] >> 4) & 15)
    }
    if at < 0 || at + size > m.ins.x[o.pr.root.d[base] - 1] { return 0 - 1 }
    return at
}

fn mr_spoil(mut o: Opt, v: int) {
    if v < 0 { return }
    if o.pr.root.d[v] != 0 { o.pr.base.d[o.pr.root.d[v] - 1] = 0 - 1 }
}

// Is v an address in a slot whose accesses are all known?
fn mr_is_split(o: Opt, v: int) -> bool {
    if o.pr.root.d[v] == 0 { return false }
    return o.pr.base.d[o.pr.root.d[v] - 1] >= 0
}

// Follows the addresses of all slots; the number of slots that can be promoted
fn mr_scan(mut m: Ir, mut o: Opt) -> int {
    ints_to(o.pr.root, m.ins.n, 0)
    ints_to(o.pr.off, m.ins.n, 0)
    ints_to(o.pr.base, m.ins.n, 0)
    ints_to(o.pr.of, m.ins.n, 0)
    mut slots = 0
    mut bytes = 0
    o.list.n = 0
    mut i = 0
    while i < o.g.tree.n {
        mut v = m.blk.first[o.g.tree.d[i]]
        while v >= 0 {
            let op = m.ins.op[v]
            o.pr.root.d[v] = 0
            o.pr.of.d[v] = 0
            if op == O_SLOT() {
                ints_push(o.list, v)
                o.pr.root.d[v] = v + 1
                o.pr.off.d[v] = 0
                o.pr.base.d[v] = 0 - 1
                if m.ins.x[v] <= 4096 && m.ins.x[v] > 0 && bytes < 1048576 {
                    o.pr.base.d[v] = bytes
                    bytes += m.ins.x[v]
                }
                slots += 1
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    if slots == 0 { return 0 }
    i = 0
    while i < o.g.tree.n {
        mut v = m.blk.first[o.g.tree.d[i]]
        while v >= 0 {
            if m.ins.op[v] != O_SLOT() { mr_scan_one(m, o, v) }
            v = m.ins.nx[v]
        }
        i += 1
    }
    ints_fill(o.pr.join, bytes, 0)
    ints_fill(o.pr.cell, bytes, 0 - 1)
    slots = 0
    i = 0
    while i < o.list.n {
        if o.pr.base.d[o.list.d[i]] >= 0 { slots += 1 }
        i += 1
    }
    return slots
}

fn mr_scan_one(mut m: Ir, mut o: Opt, v: int) {
    let op = m.ins.op[v]
    if op == O_ADD() {
        let a = m.ins.a[v]
        let b = m.ins.b[v]
        let p = if o.pr.root.d[a] != 0 { a } else { b }
        let q = if p == a { b } else { a }
        if o.pr.root.d[p] == 0 { return }
        if is_constant(m, q) {
            o.pr.root.d[v] = o.pr.root.d[p]
            o.pr.off.d[v] = o.pr.off.d[p] + m.ins.x[q]
        } else {
            mr_spoil(o, p)
            mr_spoil(o, q)
        }
        return
    }
    if op == O_LOAD() || op == O_STORE() {
        if o.pr.root.d[m.ins.a[v]] != 0 { if mr_place(m, o, v, gv_size(m, v)) < 0 { mr_spoil(o, m.ins.a[v]) } }
        mr_spoil(o, m.ins.b[v])
        if op == O_STORE() { mr_spoil(o, m.ins.c[v]) }
        return
    }
    if op == O_EXTENT() { return }
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        mr_spoil(o, use_at(m, v, i))
        i += 1
    }
}

// ---- small copies and fills -------------------------------------------------------------------------
// Copies and fills of a few bytes become loads and stores, all loads first because the
// areas may overlap. Next to a slot more is taken apart: its cells may become values.
fn mr_expand(mut m: Ir, mut o: Opt) -> bool {
    mut any = false
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            let next = m.ins.nx[v]
            let op = m.ins.op[v]
            if op == O_MCOPY() || op == O_MFILL() {
                if is_constant(m, m.ins.c[v]) {
                    let n = m.ins.x[m.ins.c[v]]
                    let inside = near_slot(m, m.ins.a[v]) || (op == O_MCOPY() && near_slot(m, m.ins.b[v]))
                    if n > 0 && n <= (if inside { 256 } else { 64 }) && (op == O_MCOPY() || is_constant(m, m.ins.b[v])) {
                        if op == O_MCOPY() { mr_copy(m, o, v, n, inside) } else { mr_fill(m, v, n, inside) }
                        ins_remove(m, v)
                        o.changed += 1
                        any = true
                    }
                }
            }
            v = next
        }
        i += 1
    }
    return any
}

fn near_slot(m: Ir, v: int) -> bool {
    let r = mem_root(m, v, 6)
    if r < 0 { return false }
    return m.ins.op[r] == O_SLOT()
}

// The next piece of a copy: 8 bytes for slots, whose fields are rarely wider, else 16
fn piece(left: int, inside: bool) -> int {
    if left >= 16 && !inside { return 16 }
    if left >= 8 { return 8 }
    if left >= 4 { return 4 }
    if left >= 2 { return 2 }
    return 1
}
fn pm_format(n: int) -> int {
    if n == 16 { return M_V() }
    if n == 8 { return M_I64() }
    if n == 4 { return M_U32() }
    if n == 2 { return M_U16() }
    return M_U8()
}

fn mr_copy(mut m: Ir, mut o: Opt, v: int, n: int, inside: bool) {
    let to = m.ins.a[v]
    let from = m.ins.b[v]
    o.work.n = 0
    mut at = 0
    while at < n {
        let s = piece(n - at, inside)
        ints_push(o.work, put_in(m, v, O_LOAD(), if s == 16 { T_V() } else { T_I64() }, from, 0 - 1, at, pm_format(s)))
        at += s
    }
    at = 0
    mut i = 0
    while at < n {
        let s = piece(n - at, inside)
        let w = put_in(m, v, O_STORE(), 0, to, 0 - 1, at, pm_format(s))
        m.ins.c[w] = o.work.d[i]
        at += s
        i += 1
    }
}

fn mr_fill(mut m: Ir, v: int, n: int, inside: bool) {
    let to = m.ins.a[v]
    let byte = m.ins.x[m.ins.b[v]] & 255
    let c = put_number(m, v, T_I64(), byte * 72340172838076673)
    let wide = n >= 16 && !inside
    let q = if wide { put_in(m, v, O_VSPLAT(), T_V(), c, 0 - 1, 0, 3) } else { 0 - 1 }
    mut at = 0
    while at < n {
        let s = piece(n - at, inside)
        let w = put_in(m, v, O_STORE(), 0, to, 0 - 1, at, pm_format(s))
        m.ins.c[w] = if s == 16 { q } else { c }
        at += s
    }
}

// ---- cells -------------------------------------------------------------------------------------------
// The slot that access v works on when it can be promoted, else -1
fn mr_slot(m: Ir, o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    if op != O_LOAD() && op != O_STORE() { return 0 - 1 }
    let r = o.pr.root.d[m.ins.a[v]]
    if r == 0 { return 0 - 1 }
    if o.pr.base.d[r - 1] < 0 { return 0 - 1 }
    return r - 1
}

fn mr_kind(m: Ir, v: int) -> int {
    let f = m.ins.k[v] & 15
    if f == M_F64() { return AK_F64() }
    if f == M_F32() { return AK_F32() }
    if f == M_V() { return AK_V() }
    if f == M_F16() || f == M_BF16() { return AK_HALF() }
    let ty = if m.ins.op[v] == O_LOAD() { m.ins.ty[v] } else { m.ins.ty[m.ins.c[v]] }
    if ty == T_I32() { return AK_I32() }
    return AK_I64()
}

// Finds the cells, what kind of value each one is, and the blocks that write it
fn mr_cells(mut m: Ir, mut o: Opt) {
    mut i = 0
    while i < o.g.tree.n {
        mut v = m.blk.first[o.g.tree.d[i]]
        while v >= 0 {
            let s = mr_slot(m, o, v)
            if s >= 0 {
                let n = gv_size(m, v)
                let at = o.pr.base.d[s] + mr_place(m, o, v, n)
                mut j = 0
                while j < n - 1 {
                    o.pr.join.d[at + j] = 1
                    j += 1
                }
                o.pr.cell.d[at] = 0
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    o.pr.start.n = 0
    o.pr.size.n = 0
    i = 0
    while i < o.list.n {
        let s = o.list.d[i]
        if o.pr.base.d[s] >= 0 { mr_cells_of(m, o, s) }
        i += 1
    }
    let n = o.pr.start.n
    ints_fill(o.pr.seen, n, 0)
    ints_fill(o.pr.across, n, 0)
    ints_fill(o.pr.defs, n, 0 - 1)
    ints_fill(o.pr.ty, n, 0)
    ints_fill(o.pr.cur, n, 0 - 1)
    o.pr.dnext.n = 0
    o.pr.dblk.n = 0
    i = 0
    while i < o.g.tree.n {
        let b = o.g.tree.d[i]
        mut v = m.blk.first[b]
        while v >= 0 {
            let s = mr_slot(m, o, v)
            if s >= 0 { mr_access(m, o, v, s, b) }
            v = m.ins.nx[v]
        }
        i += 1
    }
    i = 0
    while i < n {
        o.pr.ty.d[i] = cell_kind_of(o.pr.seen.d[i], o.pr.size.d[i])
        i += 1
    }
}

// Runs of joined bytes; bytes that no access starts at and none covers belong to no cell
fn mr_cells_of(mut m: Ir, mut o: Opt, s: int) {
    let base = o.pr.base.d[s]
    let n = m.ins.x[s]
    mut p = 0
    while p < n {
        if o.pr.cell.d[base + p] == 0 {
            let c = ints_push(o.pr.start, p)
            let from = p
            o.pr.cell.d[base + p] = c
            while o.pr.join.d[base + p] == 1 {
                p += 1
                o.pr.cell.d[base + p] = c
            }
            ints_push(o.pr.size, p + 1 - from)
        }
        p += 1
    }
}

fn mr_access(mut m: Ir, mut o: Opt, v: int, s: int, b: int) {
    let n = gv_size(m, v)
    let at = mr_place(m, o, v, n)
    let c = o.pr.cell.d[o.pr.base.d[s] + at]
    let inner = at - o.pr.start.d[c]
    mut kind = mr_kind(m, v)
    if n != o.pr.size.d[c] { kind += AK_PART() }
    if (inner & (n - 1)) != 0 { kind += AK_ODD() }
    o.pr.seen.d[c] = bor(o.pr.seen.d[c], kind)
    o.pr.of.d[v] = c + 1
    let last = if o.pr.defs.d[c] >= 0 { o.pr.dblk.d[o.pr.defs.d[c]] } else { 0 - 1 }
    if last == b { return }
    // A store of a part reads the rest
    if m.ins.op[v] == O_LOAD() || n != o.pr.size.d[c] { o.pr.across.d[c] = 1 }
    if m.ins.op[v] == O_STORE() {
        ints_push(o.pr.dblk, b)
        ints_push(o.pr.dnext, o.pr.defs.d[c])
        o.pr.defs.d[c] = o.pr.dblk.n - 1
    }
}

// The type of the value that stands for a cell, 0 when the cell has to stay in memory
fn cell_kind_of(seen: int, size: int) -> int {
    if (seen & AK_HALF()) != 0 { return 0 }
    let kinds = seen & 31
    if (seen & AK_PART()) == 0 {
        if kinds == AK_F64() { return T_F64() }
        if kinds == AK_F32() { return T_F32() }
        if kinds == AK_V() { return T_V() }
    }
    if size <= 4 && kinds == AK_I32() { return T_I32() }
    if size <= 8 { return T_I64() }
    if size == 16 && (seen & AK_ODD()) == 0 { return T_V() }
    return 0
}

// ---- where values meet ---------------------------------------------------------------------------------
// The dominance frontier of every block, as lists by position in g.order
fn frontiers(mut o: Opt) {
    ints_fill(o.pr.df, o.g.order.n, 0 - 1)
    o.pr.fnext.n = 0
    o.pr.fto.n = 0
    mut i = 0
    while i < o.g.order.n {
        let b = o.g.order.d[i]
        let n = n_preds(o.g, b)
        if n > 1 {
            mut j = 0
            while j < n {
                mut r = o.g.num.d[pred_at(o.g, b, j)]
                while r != o.g.idom.d[i] {
                    let e = o.pr.df.d[r]
                    // The list of r already ends with b when another predecessor came by
                    if e >= 0 && o.pr.fto.d[e] == b {
                        r = o.g.idom.d[i]
                    } else {
                        ints_push(o.pr.fto, b)
                        ints_push(o.pr.fnext, e)
                        o.pr.df.d[r] = o.pr.fto.n - 1
                        r = o.g.idom.d[r]
                    }
                }
                j += 1
            }
        }
        i += 1
    }
}

fn mr_phis(mut m: Ir, mut o: Opt) {
    mut c = 0
    while c < o.pr.start.n {
        if o.pr.across.d[c] == 1 && o.pr.ty.d[c] != 0 && o.pr.defs.d[c] >= 0 {
            let s = next_stamp(o)
            o.work.n = 0
            mut e = o.pr.defs.d[c]
            while e >= 0 {
                ints_push(o.work, o.g.num.d[o.pr.dblk.d[e]])
                e = o.pr.dnext.d[e]
            }
            while o.work.n > 0 {
                let p = ints_pop(o.work)
                e = o.pr.df.d[p]
                while e >= 0 {
                    let b = o.pr.fto.d[e]
                    if o.bseen.d[b] != s {
                        o.bseen.d[b] = s
                        mr_phi(m, o, c, b)
                        ints_push(o.work, o.g.num.d[b])
                    }
                    e = o.pr.fnext.d[e]
                }
            }
        }
        c += 1
    }
}

fn mr_phi(mut m: Ir, mut o: Opt, c: int, b: int) {
    let n = n_preds(o.g, b)
    let at = m.pool.n
    mut i = 0
    while i < n {
        ints_push(m.pool, pred_at(o.g, b, i))
        ints_push(m.pool, 0 - 1)
        i += 1
    }
    let v = ins_free(m, O_PHI(), o.pr.ty.d[c], at, n, 0 - 1, 0, 0)
    ins_link_before(m, v, m.blk.first[b])
    ints_to(o.pr.of, m.ins.n, 0)
    ints_to(o.pr.root, m.ins.n, 0)
    o.pr.of.d[v] = c + 1
}

// ---- renaming ---------------------------------------------------------------------------------------------
fn undef_of(mut m: Ir, mut o: Opt, ty: int) -> int {
    if o.pr.undef.d[ty] < 0 {
        o.pr.undef.d[ty] = put_in(m, m.blk.first[o.g.order.d[0]], O_UNDEF(), ty, 0 - 1, 0 - 1, 0, 0)
    }
    return o.pr.undef.d[ty]
}

fn mr_now(mut m: Ir, mut o: Opt, c: int) -> int {
    if o.pr.cur.d[c] >= 0 { return o.pr.cur.d[c] }
    return undef_of(m, o, o.pr.ty.d[c])
}

fn mr_set(mut o: Opt, c: int, v: int) {
    ints_push(o.pr.undo, c)
    ints_push(o.pr.undo, o.pr.cur.d[c])
    o.pr.cur.d[c] = v
}

fn same_bits(mut m: Ir, at: int, ty: int, v: int) -> int {
    if m.ins.ty[v] == ty { return v }
    return put_in(m, at, O_BITS(), ty, v, 0 - 1, 0, m.ins.ty[v])
}

// Integer x as the wider or narrower integer type; the upper half is zero or cut
fn to_int(mut m: Ir, at: int, ty: int, x: int) -> int {
    if m.ins.ty[x] == ty { return x }
    return put_in(m, at, if ty == T_I32() { O_TRUNC() } else { O_ZEXT() }, ty, x, 0 - 1, 0, 0)
}

// The value of load v from a cell whose value is now x
fn mr_cut(mut m: Ir, v: int, x: int, inner: int) -> int {
    let ty = m.ins.ty[v]
    let f = m.ins.k[v] & 15
    let from = m.ins.ty[x]
    let size = gv_size(m, v)
    if from == T_V() {
        if ty == T_V() { return x }
        let lane = inner / size
        if is_flt(ty) { return put_in(m, v, O_VEXT(), ty, x, 0 - 1, lane, gv_log(f)) }
        let part = put_in(m, v, O_VEXT(), if size == 8 { T_I64() } else { T_I32() }, x, 0 - 1, lane, gv_log(f))
        return mr_extend(m, v, part, f, ty)
    }
    if from == ty && (is_flt(ty) || f == M_I64()) { return x }
    mut r = x
    if from == T_F64() { r = same_bits(m, v, T_I64(), r) }
    if from == T_F32() { r = same_bits(m, v, T_I32(), r) }
    let word = m.ins.ty[r]
    if inner > 0 { r = put_in(m, v, O_SHR(), word, r, put_number(m, v, word, inner * 8), 0, 0) }
    if ty == T_F64() { return same_bits(m, v, ty, r) }
    if ty == T_F32() { return same_bits(m, v, ty, to_int(m, v, T_I32(), r)) }
    return mr_extend(m, v, r, f, ty)
}

fn mr_extend(mut m: Ir, at: int, x: int, f: int, ty: int) -> int {
    if f == M_I64() { return x }
    if f == M_U32() || f == M_I32() {
        let low = to_int(m, at, T_I32(), x)
        if ty == T_I32() { return low }
        return put_in(m, at, if f == M_I32() { O_SEXT() } else { O_ZEXT() }, ty, low, 0 - 1, 0, 0)
    }
    let r = to_int(m, at, ty, x)
    let op = if f == M_U8() { O_ZEXT8() } else if f == M_I8() { O_SEXT8() } else if f == M_U16() { O_ZEXT16() } else { O_SEXT16() }
    return put_in(m, at, op, ty, r, 0 - 1, 0, 0)
}

// The value of the cell after store v, old = its value before
fn mr_paste(mut m: Ir, v: int, old: int, cell: int, size: int, inner: int) -> int {
    let c = m.ins.c[v]
    let n = gv_size(m, v)
    let tc = m.ins.ty[c]
    if cell == T_V() {
        if tc == T_V() { return c }
        // An integer lane takes the low bits of either integer type, only 2d wants an i64
        return put_in(m, v, O_VINS(), T_V(), old, if n == 8 && is_int(tc) { to_int(m, v, T_I64(), c) } else { c }, inner / n, gv_log(m.ins.k[v] & 15))
    }
    if cell == tc && n == size { return c }
    if is_flt(cell) { return same_bits(m, v, cell, c) }
    mut x = c
    if tc == T_F64() { x = same_bits(m, v, T_I64(), x) }
    if tc == T_F32() { x = same_bits(m, v, T_I32(), x) }
    x = to_int(m, v, cell, x)
    if n == size { return x }
    let mask = low_mask(8 * n)
    x = put_in(m, v, O_AND(), cell, x, put_number(m, v, cell, mask), 0, 0)
    if inner > 0 { x = put_in(m, v, O_SHL(), cell, x, put_number(m, v, cell, inner * 8), 0, 0) }
    let rest = put_in(m, v, O_AND(), cell, old, put_number(m, v, cell, (mask << (inner * 8)) ^ (0 - 1)), 0, 0)
    return put_in(m, v, O_OR(), cell, rest, x, 0, 0)
}

// Position of block p among the predecessors of s, which are sorted by their place in the order
fn pm_pred_index(g: Cfg, s: int, p: int) -> int {
    let want = g.num.d[p]
    mut lo = 0
    mut hi = n_preds(g, s) - 1
    while lo < hi {
        let mid = (lo + hi) / 2
        if g.num.d[pred_at(g, s, mid)] < want { lo = mid + 1 } else { hi = mid }
    }
    return lo
}

fn mr_block(mut m: Ir, mut o: Opt, b: int) {
    mut v = m.blk.first[b]
    while v >= 0 {
        let next = m.ins.nx[v]
        // Nobody asks how far a slot goes that is only accessed at known places
        if m.ins.op[v] == O_EXTENT() { if mr_is_split(o, m.ins.a[v]) { ins_remove(m, v) } }
        let c = o.pr.of.d[v] - 1
        if c >= 0 {
            let ty = o.pr.ty.d[c]
            if ty != 0 {
                if m.ins.op[v] == O_PHI() {
                    mr_set(o, c, v)
                } else {
                    let inner = mr_place(m, o, v, gv_size(m, v)) - o.pr.start.d[c]
                    if m.ins.op[v] == O_LOAD() {
                        known_early(o, m, v)
                        let cut = mr_cut(m, v, mr_now(m, o, c), inner)
                        m.ins.fwd[v] = cut
                    } else {
                        m.ins.c[v] = settled(m, o, m.ins.c[v])
                        let whole = gv_size(m, v) == o.pr.size.d[c]
                        mr_set(o, c, mr_paste(m, v, if whole { 0 - 1 } else { mr_now(m, o, c) }, ty, o.pr.size.d[c], inner))
                    }
                    ins_remove(m, v)
                    o.changed += 1
                    ints_to(o.pr.of, m.ins.n, 0)
                    ints_to(o.pr.root, m.ins.n, 0)
                }
            }
        }
        v = next
    }
    // Two edges to one block take two places next to each other
    let n = n_succ(m, b)
    mut j = 0
    while j < n {
        let s = succ_at(m, b, j)
        v = m.blk.first[s]
        while v >= 0 && m.ins.op[v] == O_PHI() {
            let c = o.pr.of.d[v] - 1
            if c >= 0 {
                mut i = pm_pred_index(o.g, s, b)
                let x = mr_now(m, o, c)
                while i < m.ins.b[v] && m.pool.d[m.ins.a[v] + 2 * i] == b {
                    m.pool.d[m.ins.a[v] + 2 * i + 1] = x
                    i += 1
                }
            }
            v = m.ins.nx[v]
        }
        j += 1
    }
}

// ---- regions whose memory nobody reads -----------------------------------------------------------
// The record of a region is a slot. When everything that comes from it (its fields, the memory taken from it) is only used to take more, to
// write into that memory and to give it back, then the program does the same without: the writes, the calls and the record go. After inlining
// that is so for most loops, whose region holds nothing or a copy that was only made to be taken apart again.
//
// o.pr.root: value to the slot + 1 it comes from, 0 = none; o.pr.off of a slot: 1 = it is used otherwise. What is left of the branches on such
// values takes them as 0, which is one of the states the region could be in.
fn idle_regions(mut m: Ir, mut o: Opt) {
    ints_to(o.pr.root, m.ins.n, 0)
    ints_to(o.pr.off, m.ins.n, 0)
    mut slots = 0
    mut calls = 0
    for i in irange(0, o.g.order.n) {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            o.pr.root.d[v] = 0
            let op = m.ins.op[v]
            if op == O_SLOT() && m.ins.x[v] == 48 { o.pr.root.d[v] = v + 1 ; o.pr.off.d[v] = 0 ; slots += 1 }
            if op == O_CALLX() { calls += b2i(is_region_call(m, v)) }
            v = m.ins.nx[v]
        }
    }
    if slots == 0 || calls == 0 { return }
    // What comes from a record; phis of loops need another walk
    mut again = true
    while again {
        again = false
        for j in irange(0, o.g.order.n) {
            mut w = m.blk.first[o.g.order.d[j]]
            while w >= 0 {
                if o.pr.root.d[w] == 0 { let r = idle_from(m, o, w) ; if r != 0 { o.pr.root.d[w] = r ; again = true } }
                w = m.ins.nx[w]
            }
        }
    }
    for l in irange(0, o.g.order.n) {
        mut x = m.blk.first[o.g.order.d[l]]
        while x >= 0 {
            for u in irange(0, n_uses(m, x)) {
                let y = use_at(m, x, u)
                if y >= 0 { if o.pr.root.d[y] != 0 { if !idle_use(m, o, x, u, y) { o.pr.off.d[o.pr.root.d[y] - 1] = 1 } } }
            }
            x = m.ins.nx[x]
        }
    }
    mut any = false
    for q in irange(0, o.g.order.n) {
        mut z = m.blk.first[o.g.order.d[q]]
        while z >= 0 {
            let next = m.ins.nx[z]
            let s = idle_part(m, o, z)
            if s > 0 { if o.pr.off.d[s - 1] == 0 && m.ins.op[s - 1] == O_SLOT() {
                if m.ins.ty[z] != T_NONE() { replace_with(m, z, put_number(m, z, m.ins.ty[z], 0)) }
                ins_remove(m, z)
                o.changed += 1
                any = true
            } }
            z = next
        }
    }
    if any { settle_all(m, o) }
}

fn is_region_call(m: Ir, v: int) -> bool {
    let n = m.ins.x[v]
    return name_is(m.names, n, "rt_region_reset") || name_is(m.names, n, "rt_region_free") || name_is(m.names, n, "rt_region_more")
}

fn idle_root(o: Opt, v: int) -> int { return if v < 0 { 0 } else { o.pr.root.d[v] } }

// The record + 1 that w comes from: a field, memory taken from it, an address made from one, or the same one on every way
fn idle_from(m: Ir, o: Opt, w: int) -> int {
    let op = m.ins.op[w]
    let a = m.ins.a[w]
    if op == O_LOAD() { let r = idle_root(o, a) ; return if r != 0 && r == a + 1 { r } else { 0 } }
    if op == O_CALLX() { if m.ins.ty[w] == T_I64() && m.ins.b[w] == 3 && is_region_call(m, w) { return idle_root(o, m.pool.d[a]) } ; return 0 }
    if op == O_ADD() || op == O_SUB() || op == O_AND() || op == O_ICMP() { let x = idle_root(o, a) ; return if x != 0 { x } else { idle_root(o, m.ins.b[w]) } }
    if op == O_PHI() { for i in irange(0, m.ins.b[w]) { let y = idle_root(o, m.pool.d[a + 2 * i + 1]) ; if y != 0 { return y } } }
    return 0
}

// A comparison of addresses can control something observable. A branch
// can disappear with the region only when the paths immediately rejoin
// and differ exclusively in operations that disappear with it.
fn idle_arm(m: Ir, o: Opt, b: int, r: int) -> int {
    let last = m.blk.last[b]
    if m.ins.op[last] != O_JMP() { return 0 - 1 }
    mut v = m.blk.first[b]
    while v != last {
        if idle_part(m, o, v) != r { return 0 - 1 }
        v = m.ins.nx[v]
    }
    return m.ins.b[last]
}

fn idle_branch(m: Ir, o: Opt, w: int, r: int) -> bool {
    let b = m.ins.blk[w]
    let yes = m.ins.b[w]
    let no = m.ins.c[w]
    if b == yes || b == no { return false }
    if yes == no { return true }
    let a = idle_arm(m, o, yes, r)
    let c = idle_arm(m, o, no, r)
    mut join = a
    mut left = yes
    mut right = no
    if a == no { right = b }
    else if c == yes { join = c ; left = b }
    else if a != c { return false }
    if join < 0 || join == b { return false }
    mut v = m.blk.first[join]
    while lp_is_phi(m, v) {
        if idle_root(o, v) != r && lp_phi_of(m, v, left) != lp_phi_of(m, v, right) { return false }
        v = m.ins.nx[v]
    }
    return true
}

// w uses y, which comes from a record, as operand number u. Is that part of taking memory, writing into it and giving it back?
fn idle_use(m: Ir, o: Opt, w: int, u: int, y: int) -> bool {
    let op = m.ins.op[w]
    let r = o.pr.root.d[y]
    let record = r == y + 1
    if op == O_LOAD() { return record && u == 0 && m.ins.b[w] < 0 && m.ins.ty[w] == T_I64() }
    if op == O_STORE() {
        // Into the record: zero, or what comes from it. Into its memory: anything; what is stored there is gone as well
        let to = m.ins.a[w]
        if to < 0 { return false }
        if o.pr.root.d[to] != r { return false }
        if m.ins.b[w] == y { return false }
        if to != r - 1 { return true }
        let c = m.ins.c[w]
        if m.ins.b[w] >= 0 || c == r - 1 { return false }
        return o.pr.root.d[c] == r || (m.ins.op[c] == O_CONST() && m.ins.x[c] == 0)
    }
    if op == O_CALLX() {
        if !record || u != 0 || !is_region_call(m, w) { return false }
        // A piece whose size is not known, or is large, may fail for lack of memory: that is an end of the program which has to stay
        if m.ins.b[w] != 3 { return true }
        let size = m.pool.d[m.ins.a[w] + 1]
        return m.ins.op[size] == O_CONST() && m.ins.x[size] >= 0 && m.ins.x[size] <= 65536
    }
    if op == O_MCOPY() { return u == 0 && !record && idle_root(o, m.ins.b[w]) == 0 && idle_root(o, m.ins.c[w]) == 0 }
    if op == O_EXTENT() { return u == 0 && !record }
    if record { return false }
    // Values made from it stay among themselves and numbers
    if op == O_ADD() || op == O_SUB() || op == O_AND() || op == O_ICMP() { return idle_mate(m, o, m.ins.a[w], r) && idle_mate(m, o, m.ins.b[w], r) }
    if op == O_PHI() {
        for i in irange(0, m.ins.b[w]) { if !idle_mate(m, o, m.pool.d[m.ins.a[w] + 2 * i + 1], r) { return false } }
        return true
    }
    return op == O_BR() && u == 0 && m.ins.op[y] == O_ICMP() && idle_branch(m, o, w, r)
}

fn idle_mate(m: Ir, o: Opt, x: int, r: int) -> bool {
    if m.ins.op[x] == O_CONST() { return true }
    return o.pr.root.d[x] == r && x != r - 1
}

// The record + 1 with which z goes: all that reads or writes it or its memory
fn idle_part(m: Ir, o: Opt, z: int) -> int {
    let op = m.ins.op[z]
    if op == O_LOAD() || op == O_STORE() || op == O_MCOPY() || op == O_EXTENT() { return idle_root(o, m.ins.a[z]) }
    if op == O_CALLX() { return if is_region_call(m, z) { idle_root(o, m.pool.d[m.ins.a[z]]) } else { 0 } }
    return 0
}

// Slots of function f become values where that is possible; o.g is up to date
fn promote(mut m: Ir, mut o: Opt) -> bool {
    let before = o.changed
    idle_regions(m, o)
    mr_expand(m, o)
    opt_room(o, m)
    if mr_scan(m, o) == 0 { return o.changed != before }
    ints_fill(o.pr.undef, 8, 0 - 1)
    mr_cells(m, o)
    frontiers(o)
    mr_phis(m, o)
    o.pr.undo.n = 0
    o.pr.marks.n = 0
    o.work.n = 0
    mut i = 0
    while i < o.g.tree.n {
        let b = o.g.tree.d[i]
        // Leave the subtrees that do not contain b
        mut inside = false
        while !inside && o.work.n > 0 {
            if dominates(o.g, o.work.d[o.work.n - 1], b) {
                inside = true
            } else {
                ints_pop(o.work)
                let mark = ints_pop(o.pr.marks)
                while o.pr.undo.n > mark {
                    let old = ints_pop(o.pr.undo)
                    o.pr.cur.d[ints_pop(o.pr.undo)] = old
                }
            }
        }
        ints_push(o.work, b)
        ints_push(o.pr.marks, o.pr.undo.n)
        mr_block(m, o, b)
        i += 1
    }
    settle_all(m, o)
    return o.changed != before
}

// ---- dead stores ----------------------------------------------------------------------------------------------
// Going backwards, the places that will be written again before anybody reads them.
// A block hands its list to its predecessor when it is the only one.
fn DS_MOST() -> int { return 24 }

struct Dead { base: i64_buf, index: i64_buf, at: i64_buf, size: i64_buf, scale: i64_buf, n: int }

fn dead_new() -> Dead { return Dead { base: i64_buf(DS_MOST()), index: i64_buf(DS_MOST()), at: i64_buf(DS_MOST()), size: i64_buf(DS_MOST()), scale: i64_buf(DS_MOST()), n: 0 } }

fn ds_drop(mut o: Opt, i: int) {
    let l = o.dead.n - 1
    o.dead.base[i] = o.dead.base[l]
    o.dead.index[i] = o.dead.index[l]
    o.dead.at[i] = o.dead.at[l]
    o.dead.size[i] = o.dead.size[l]
    o.dead.scale[i] = o.dead.scale[l]
    o.dead.n = l
}

fn ds_add(m: Ir, mut o: Opt, v: int) {
    if o.dead.n == DS_MOST() { ds_drop(o, 0) }
    o.dead.base[o.dead.n] = m.ins.a[v]
    o.dead.index[o.dead.n] = m.ins.b[v]
    o.dead.at[o.dead.n] = m.ins.x[v]
    o.dead.size[o.dead.n] = gv_size(m, v)
    o.dead.scale[o.dead.n] = m.ins.k[v] & 240
    o.dead.n += 1
}

fn ds_covered(m: Ir, o: Opt, v: int) -> bool {
    mut i = 0
    while i < o.dead.n {
        if o.dead.base[i] == m.ins.a[v] && o.dead.index[i] == m.ins.b[v] && o.dead.scale[i] == (m.ins.k[v] & 240) {
            if o.dead.at[i] <= m.ins.x[v] && m.ins.x[v] + gv_size(m, v) <= o.dead.at[i] + o.dead.size[i] { return true }
        }
        i += 1
    }
    return false
}

// Instruction v reads memory: places it may read are not dead in front of it
fn ds_read(m: Ir, mut o: Opt, v: int) {
    let op = m.ins.op[v]
    let root = if op == O_LOAD() { gv_place_root(m, v) } else { 0 - 1 }
    mut i = 0
    while i < o.dead.n {
        let r = mem_root(m, o.dead.base[i], 6)
        mut apart = false
        if op == O_LOAD() {
            apart = root != GAVE_UP() && r != GAVE_UP() && root != r && (is_own_slot(m, o, r) || is_own_slot(m, o, root))
            if !apart {
                ad_start(o)
                ad_place(m, o, m.ins.a[v], m.ins.b[v], m.ins.k[v] & 240, m.ins.x[v], 1)
                ad_place(m, o, o.dead.base[i], o.dead.index[i], o.dead.scale[i], o.dead.at[i], 0 - 1)
                apart = ad_apart(o, gv_size(m, v), o.dead.size[i])
            }
        } else if op != O_MCOPY() {
            apart = is_own_slot(m, o, r)
        }
        if apart { i += 1 } else { ds_drop(o, i) }
    }
}

// Own slots that nobody reads: gv.open gets 2 for those that are read
fn ds_mark_read(mut m: Ir, mut o: Opt) {
    mut i = 0
    while i < o.g.order.n {
        mut v = m.blk.first[o.g.order.d[i]]
        while v >= 0 {
            let op = m.ins.op[v]
            if op == O_LOAD() || op == O_MCOPY() {
                let r = mem_root(m, if op == O_LOAD() { m.ins.a[v] } else { m.ins.b[v] }, 6)
                if r >= 0 { if m.ins.op[r] == O_SLOT() && o.gv.open.d[r] == 0 { o.gv.open.d[r] = 2 } }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

fn dead_stores(mut m: Ir, mut o: Opt) -> bool {
    let before = o.changed
    gv_room(o, m)
    gv_open_slots(m, o)
    ds_mark_read(m, o)
    mut i = o.g.order.n - 1
    mut from = 0 - 1
    while i >= 0 {
        let b = o.g.order.d[i]
        // The list of the block handled last still counts when b leads only there
        let n = n_succ(m, b)
        if !(n == 1 && from >= 0 && succ_at(m, b, 0) == from) { o.dead.n = 0 }
        let ends = m.ins.op[m.blk.last[b]] == O_RET() || m.ins.op[m.blk.last[b]] == O_TRAP() || m.ins.op[m.blk.last[b]] == O_UNREACH()
        mut v = m.blk.last[b]
        mut last = ends
        while v >= 0 {
            let prev = m.ins.pv[v]
            let op = m.ins.op[v]
            if op == O_STORE() {
                let r = gv_place_root(m, v)
                let unread = is_own_slot(m, o, r) && (last || o.gv.open.d[r] == 0)
                if unread || ds_covered(m, o, v) {
                    ins_remove(m, v)
                    o.changed += 1
                } else {
                    ds_add(m, o, v)
                }
            } else if op == O_MFILL() || op == O_MCOPY() || op == O_LOAD() || (m.ops.flags[op] & 24) != 0 {
                if op == O_LOAD() || op == O_MCOPY() { last = false }
                if op_is_call(op) {
                    // A pure call reads nothing; others may read what they can reach
                    if (call_attr(m, v) & 1) == 0 { ds_read(m, o, v) }
                } else if op != O_MFILL() {
                    ds_read(m, o, v)
                }
            }
            v = prev
        }
        from = b
        i -= 1
    }
    return o.changed != before
}
