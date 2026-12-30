// Kernels as text of the Metal shading language. Contract: docs/gpu.md
//
//   mut x = msl_new()
//   msl_label(x, offset, name)     name of a field of the environment, for people who read the text
//   msl_text(x, r, k, m, o)        k as gpu_prepare left it; the text is added to o, k.bad and k.msg say what does not work
//   msl_blob(x, r, m, fun, addresses, rounds, b)        everything rt_gpu_kernel wants: texts and launch rows of all levels
//   msl_kernels(ks, m)             replaces all kernels of a program by such blobs: what the driver calls after the lowering
//
// The text depends only on the kernel: sites are numbered from 0 in the order of the text (x.sites says which ones they are),
// so a change somewhere else in the program does not make the vendor's compiler work again.
//
// Steps: which values are variables and which stand where they are used (msl_ways), their C types, fields of the
// environment, arrays of slots; nested text (gpu_shape.r). Then the text is made twice. The first time only shows in which
// block of the text every variable is needed.

fn MW_NONE() -> int { return 0 }        // nobody needs it
fn MW_EXPR() -> int { return 1 }        // stands where it is used
fn MW_VAR() -> int { return 2 }         // a variable
fn MW_DOES() -> int { return 3 }        // a statement without a value

struct MslAt { dry: int, cur: int, node: int, tab: int, need: int, count: int }
struct MslAccess { base: int, index: int, shift: int, offset: int, fmt: int }
// Fields of the environment: offset, format, 1 = a pointer, 2 = one that is written through, and to what; name or -1, -2 = no
// field; of = value to field
struct MslField { off: Ints, fmt: Ints, ptr: Ints, elem: Ints, name: Ints, of: Ints }
// Arrays for slots and data: format of the elements or -1 = bytes; of, base = value to array and to the place in it
struct MslArea { kind: Ints, fmt: Ints, bytes: Ints, dat: Ints, of: Ints, base: Ints, pool: int }
// Users of a value: how many, the last one, the block of the edge if it is a phi; root and load: statement and values in it;
// place and epoch: block it is printed in and writes in front of it there; ends: writes of a block
struct MslUse { uses: Ints, user: Ints, edge: Ints, root: Ints, load: Ints, place: Ints, epoch: Ints, ends: Ints }

struct Msl {
    s: GpuShape, o: Bytes, at: MslAt, u: MslUse, field: MslField, area: MslArea,
    how: Ints, ty: Ints, lazy: Ints,                    // value: MW_..., CT_..., 1 = its users treat tiny numbers as zero
    id: Ints, spot: Ints, first: Ints, temp: Ints,      // value: number, list it is declared in, node that sets it first
    hoist: Ints, near: Ints,                            // node: variables declared in front of it
    shown: Ints,                                        // node: 1 = it has text
    frame: Ints, lines: Ints, solo: Ints,               // list: list that holds its variables, nodes with text, the only one
    quiet: Ints, axis: Ints,                            // block: prints nothing; x y z: 1 = used, 2 = as int
    sites: Ints, local: Ints, names: Ints, work: Ints, list: Ints, waits: Ints
}

fn msl_new() -> Msl {
    return Msl {
        s: gpu_shape_new(), o: bytes_new(4096), at: MslAt { dry: 0, cur: 0, node: 0, tab: 0, need: 0, count: 0 },
        u: MslUse { uses: ints_new(64), user: ints_new(64), edge: ints_new(64), root: ints_new(64), load: ints_new(64), place: ints_new(64), epoch: ints_new(64), ends: ints_new(64) },
        field: MslField { off: ints_new(16), fmt: ints_new(16), ptr: ints_new(16), elem: ints_new(16), name: ints_new(16), of: ints_new(64) },
        area: MslArea { kind: ints_new(8), fmt: ints_new(8), bytes: ints_new(8), dat: ints_new(8), of: ints_new(64), base: ints_new(64), pool: 0 },
        how: ints_new(64), ty: ints_new(64), lazy: ints_new(64), id: ints_new(64), spot: ints_new(64), first: ints_new(64), temp: ints_new(64),
        hoist: ints_new(64), near: ints_new(64), shown: ints_new(64), frame: ints_new(64), lines: ints_new(64), solo: ints_new(64), quiet: ints_new(64), axis: ints_new(8),
        sites: ints_new(16), local: ints_new(16), names: ints_new(16), work: ints_new(16), list: ints_new(16), waits: ints_new(64)
    }
}

fn msl_label(mut x: Msl, offset: int, name: int) {
    ints_push(x.names, offset)
    ints_push(x.names, name)
}

// ---- the environment -------------------------------------------------------------------------------------------------------------
fn msl_from_env(k: Gpu, m: Ir, v: int) -> bool {
    if m.ins.op[v] != O_LOAD() || m.ins.b[v] >= 0 { return false }
    let a = m.ins.a[v]
    return m.ins.op[a] == O_PARAM() && gpu_get(k.kind, a) == GS_ENV() && (m.ins.k[v] & 15) <= M_F64()
}

// Can a field of one format be read with another one? The low half of a long number is common after gpu_narrow.r
fn msl_field_holds(have: int, want: int) -> bool { return have == want || (want >= M_U32() && want <= M_I32() && have >= M_U32() && have <= M_I64()) }

fn msl_field_at(x: Msl, off: int, fmt: int) -> int {
    mut i = 0
    while i < x.field.off.n {
        if x.field.off.d[i] == off && msl_field_holds(x.field.fmt.d[i], fmt) { return i }
        i += 1
    }
    return 0 - 1
}

// Is there a field that the new format holds? Then it gets this format
fn msl_field_wider(mut x: Msl, off: int, fmt: int) -> bool {
    for i in irange(0, x.field.off.n) {
        if x.field.off.d[i] == off && msl_field_holds(fmt, x.field.fmt.d[i]) {
            x.field.fmt.d[i] = fmt
            return true
        }
    }
    return false
}

fn msl_fields(mut x: Msl, r: GpuRange, k: Gpu, m: Ir) {
    x.field.off.n = 0
    x.field.fmt.n = 0
    ints_fill(x.field.of, m.ins.n, 0 - 1)
    mut i = 0
    while i < k.g.order.n {
        mut v = m.blk.first[k.g.order.d[i]]
        while v >= 0 {
            if msl_from_env(k, m, v) {
                let off = m.ins.x[v]
                let fmt = m.ins.k[v] & 15
                mut known = msl_field_at(x, off, fmt) >= 0
                if !known { known = msl_field_wider(x, off, fmt) }
                if !known {
                    // Sorted by offset
                    ints_push(x.field.off, off)
                    ints_push(x.field.fmt, fmt)
                    mut j = x.field.off.n - 1
                    while j > 0 && x.field.off.d[j - 1] > off {
                        x.field.off.d[j] = x.field.off.d[j - 1]
                        x.field.fmt.d[j] = x.field.fmt.d[j - 1]
                        j -= 1
                    }
                    x.field.off.d[j] = off
                    x.field.fmt.d[j] = fmt
                }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    msl_field_kinds(x, r, k, m)
}

// What cannot be a field (it lies across another one) is read from the bytes of the environment
fn msl_field_ok(x: Msl, i: int) -> bool {
    let off = x.field.off.d[i]
    let size = ct_size(x.field.fmt.d[i])
    if off < 0 || (off & (size - 1)) != 0 { return false }
    mut j = i - 1
    while j >= 0 {
        if x.field.name.d[j] != 0 - 2 { return x.field.off.d[j] + ct_size(x.field.fmt.d[j]) <= off }
        j -= 1
    }
    return true
}

fn msl_field_kinds(mut x: Msl, r: GpuRange, k: Gpu, m: Ir) {
    let n = x.field.off.n
    ints_fill(x.field.ptr, n, 0)
    ints_fill(x.field.elem, n, 0 - 1)
    ints_fill(x.field.name, n, 0 - 1)
    mut i = 0
    while i < n {
        if !msl_field_ok(x, i) { x.field.name.d[i] = 0 - 2 }
        i += 1
    }
    i = 0
    while i < k.g.order.n {
        mut v = m.blk.first[k.g.order.d[i]]
        while v >= 0 {
            if msl_from_env(k, m, v) {
                let g = msl_field_at(x, m.ins.x[v], m.ins.k[v] & 15)
                if x.field.name.d[g] != 0 - 2 { x.field.of.d[v] = g }
                // gpu_range.r has marked the captured addresses
                if gpu_get(r.gone, v) == 2 { x.field.ptr.d[g] = 1 }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
    i = 0
    while i < k.g.order.n {
        mut w = m.blk.first[k.g.order.d[i]]
        while w >= 0 {
            let op = m.ins.op[w]
            if op == O_LOAD() || op == O_STORE() { msl_points(x, m.ins.a[w], m.ins.k[w] & 15) }
            if op == O_STORE() { msl_written(x, m.ins.a[w]) }
            if op >= O_ALOAD() && op <= O_ACAS() {
                // The place of an element is computed in front of the operation: base + index * size
                mut u = m.ins.a[w]
                if m.ins.op[u] == O_ADD() { u = if msl_is_pointer(x, m.ins.b[u]) { m.ins.b[u] } else { m.ins.a[u] } }
                msl_points(x, u, if msl_atomic_wide(m, w) { M_I64() } else { M_I32() })
                msl_written(x, u)
            }
            if op == O_MCOPY() || op == O_MFILL() {
                msl_points(x, m.ins.a[w], M_U8())
                msl_written(x, m.ins.a[w])
                if op == O_MCOPY() { msl_points(x, m.ins.b[w], M_U8()) }
            }
            w = m.ins.nx[w]
        }
        i += 1
    }
    i = 0
    while i < x.names.n {
        let f = msl_field_near(x, x.names.d[i])
        if f >= 0 { x.field.name.d[f] = x.names.d[i + 1] }
        i += 2
    }
}

fn msl_is_pointer(x: Msl, v: int) -> bool {
    let g = gpu_get(x.field.of, v)
    if g < 0 { return false }
    return x.field.ptr.d[g] > 0
}

fn msl_field_near(x: Msl, off: int) -> int {
    for i in irange(0, x.field.off.n) { if x.field.off.d[i] == off && x.field.name.d[i] != 0 - 2 { return i } }
    return 0 - 1
}

// Address u is followed to an element of this format: its field is a pointer
fn msl_points(mut x: Msl, u: int, fmt: int) {
    let g = gpu_get(x.field.of, u)
    if g < 0 { return }
    if x.field.fmt.d[g] != M_I64() { return }
    x.field.ptr.d[g] = max2(x.field.ptr.d[g], 1)
    if x.field.elem.d[g] < 0 && fmt <= M_F64() { x.field.elem.d[g] = fmt }
}
fn msl_written(mut x: Msl, u: int) {
    let g = gpu_get(x.field.of, u)
    if g >= 0 { if x.field.ptr.d[g] == 1 { x.field.ptr.d[g] = 2 } }
}

fn msl_field_name(mut x: Msl, m: Ir, g: int) {
    let name = x.field.name.d[g]
    if name >= 0 {
        let at = x.o.n
        msl_ident(x.o, m, name)
        if msl_reserved(x.o, at) { put(x.o, 95) }
        // Two fields with the same name
        for i in irange(0, x.field.name.n) {
            if i != g && x.field.name.d[i] == name {
                put(x.o, 95)
                put_int(x.o, x.field.off.d[g])
                return
            }
        }
        return
    }
    let f = x.field.fmt.d[g]
    put(x.o, if x.field.ptr.d[g] > 0 { 112 } else if f == M_F32() || f == M_F16() || f == M_BF16() { 102 } else { 110 })
    put_int(x.o, x.field.off.d[g])
}

// A name of the source as a name of C: other characters become _
fn msl_ident(mut o: Bytes, m: Ir, name: int) {
    let at = m.names.start.d[name]
    let n = m.names.size.d[name]
    for i in irange(0, n) {
        let c = m.names.text.d[at + i]
        let good = (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95
        if i == 0 && c >= 48 && c <= 57 { put(o, 95) }
        put(o, if good { c } else { 95 })
    }
    if n == 0 { put(o, 95) }
}

// Words of the language and of its header, some of which are macros. A name that begins with them is no problem
fn msl_reserved(o: Bytes, at: int) -> bool {
    let words = " alignas alignof and and_eq array asm assert atomic auto bfloat bitand bitor bool break case catch char char8_t class compl const constant constexpr const_cast continue coherent decltype default defined delete depth2d device do double dynamic_cast else enum explicit export extern false float for fragment friend goto half if inline int int8_t int16_t int32_t int64_t kernel long matrix u8 i8 u16 i16 u32 i32 i64 f16 bf16 f32 f64 mesh mutable namespace new noexcept not not_eq nullptr object object_data operator or or_eq packed private protected ptrdiff_t public ray_data register reinterpret_cast return sampler short signed simd size_t sizeof static static_assert static_cast struct switch template texture2d this thread threadgroup threadgroup_imageblock throw true try typedef typeid typename uchar uint uint8_t uint16_t uint32_t uint64_t ulong union unsigned ushort using vec vertex virtual visible void volatile wchar_t while xor xor_eq unix linux INFINITY NAN MAXFLOAT HUGE_VALF e g "
    let n = o.n - at
    mut i = 0
    while i + n + 1 < len(words) {
        mut j = 0
        while j < n && words[i + 1 + j] == o.d[at + j] { j += 1 }
        if j == n && words[i] == 32 && words[i + 1 + n] == 32 { return true }
        i += 1
        while words[i] != 32 { i += 1 }
    }
    return n > 1 && o.d[at] == 95 && o.d[at + 1] == 95 || n > 2 && o.d[at] == 114 && o.d[at + 1] == 116 && o.d[at + 2] == 95
}

// ---- which values become variables -----------------------------------------------------------------------------------------------
// Costs nothing where it is used, or is only another view of its operand
fn msl_free(x: Msl, m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op <= O_PARAM() || op == O_SLOT() || op == O_ADDR() || op == O_UNDEF() { return true }
    if op >= O_SEXT() && op <= O_TRUNC() { return true }
    return op == O_LOAD() && x.field.of.d[v] >= 0
}

fn msl_writes(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_CALLX() && gpu_is_wg(m, v) >= 4 { return true }
    return op == O_STORE() || op == O_MCOPY() || op == O_MFILL() || (op >= O_ASTORE() && op <= O_FENCE())
}

fn msl_atomic_wide(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_ALOAD() { return m.ins.ty[v] == T_I64() }
    return m.ins.ty[m.ins.b[v]] == T_I64()
}

fn msl_ways(mut x: Msl, k: Gpu, m: Ir) {
    let n = m.ins.n
    ints_fill(x.how, n, MW_NONE())
    ints_fill(x.temp, n, 0)             // 1 = the condition of a check
    ints_fill(x.u.uses, n, 0)
    ints_fill(x.u.user, n, 0 - 1)
    ints_fill(x.u.edge, n, 0 - 1)
    ints_fill(x.u.root, n, 0 - 1)
    ints_fill(x.u.load, n, 0)
    ints_fill(x.u.place, n, 0 - 1)
    ints_fill(x.u.epoch, n, 0)
    ints_fill(x.u.ends, m.blk.n, 0)
    x.axis.d[3] = 0
    mut i = 0
    while i < k.g.order.n {
        let b = k.g.order.d[i]
        mut writes = 0
        mut v = m.blk.first[b]
        while v >= 0 {
            let wg = gpu_is_wg(m, v)
            if wg > 0 {
                x.axis.d[3] = bor(x.axis.d[3], if wg >= 5 { 3 } else { 1 })
            }
            x.u.epoch.d[v] = writes
            if msl_writes(m, v) { writes += 1 }
            if m.ins.op[v] == O_PHI() { msl_phi_uses(x, m, v) }
            v = m.ins.nx[v]
        }
        x.u.ends.d[b] = writes
        i += 1
    }
    while i > 0 {
        i -= 1
        mut w = m.blk.last[k.g.order.d[i]]
        while w >= 0 {
            msl_way(x, k, m, w)
            w = m.ins.pv[w]
        }
    }
    ints_fill(x.temp, n, 0 - 1)
}

fn msl_phi_uses(mut x: Msl, m: Ir, v: int) {
    let at = m.ins.a[v]
    mut i = 0
    while i < m.ins.b[v] {
        let u = m.pool.d[at + 2 * i + 1]
        if u != v {
            x.u.uses.d[u] += 1
            x.u.user.d[u] = v
            x.u.edge.d[u] = m.pool.d[at + 2 * i]
        }
        i += 1
    }
}

fn msl_way(mut x: Msl, k: Gpu, m: Ir, v: int) {
    let op = m.ins.op[v]
    let uses = x.u.uses.d[v]
    if op == O_PHI() {
        x.how.d[v] = MW_VAR()
        return
    }
    mut way = MW_VAR()
    if gpu_keeps(m, v) {
        if uses == 0 || m.ins.ty[v] == T_NONE() { way = MW_DOES() }
    } else if uses == 0 {
        return
    } else if msl_free(x, m, v) {
        way = MW_EXPR()
        if uses == 1 { msl_inherit(x, m, v) }
    } else if uses == 1 {
        if msl_inline(x, k, m, v) { way = MW_EXPR() }
    }
    x.how.d[v] = way
    if way != MW_EXPR() {
        x.u.place.d[v] = m.ins.blk[v]
        x.u.root.d[v] = v
    }
    // A check writes its operands twice, in the condition and in the record; what is only a view hands its users on
    mut weight = 1
    if msl_free(x, m, v) { weight = uses }
    if op == O_CHKIDX() || (op >= O_SADDT() && op <= O_UMULT()) || (op == O_ICMP() && x.temp.d[v] == 1) { weight = 2 }
    if op == O_CHK() { x.temp.d[m.ins.a[v]] = 1 }
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        let u = use_at(m, v, i)
        if u >= 0 {
            x.u.uses.d[u] += weight
            x.u.user.d[u] = v
            x.u.edge.d[u] = 0 - 1
        }
        i += 1
    }
}

// Where the only user of v prints it: block, writes in front of it, statement
fn msl_inherit(mut x: Msl, m: Ir, v: int) {
    let u = x.u.user.d[v]
    let from = x.u.edge.d[v]
    if from >= 0 {
        x.u.place.d[v] = from
        x.u.epoch.d[v] = x.u.ends.d[from]
        x.u.root.d[v] = v
    } else if x.how.d[u] == MW_EXPR() {
        x.u.place.d[v] = x.u.place.d[u]
        x.u.epoch.d[v] = x.u.epoch.d[u]
        x.u.root.d[v] = x.u.root.d[u]
    } else {
        x.u.place.d[v] = m.ins.blk[u]
        x.u.epoch.d[v] = x.u.epoch.d[u]
        x.u.root.d[v] = u
    }
}

fn msl_inline(mut x: Msl, k: Gpu, m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    let pure = (op >= O_ADD() && op <= O_TRUNC()) || (op >= O_FADD() && op <= O_FNMA()) || (op >= O_SITOF() && op <= O_SELECT()) || op == O_CALLX() || op == O_LOAD()
    if !pure { return false }
    let own = x.u.epoch.d[v]
    msl_inherit(x, m, v)
    let b = m.ins.blk[v]
    let to = x.u.place.d[v]
    let r = x.u.root.d[v]
    // Memory may have changed until then; and nothing is done again in a loop
    mut fits = to >= 0 && (op != O_LOAD() || (to == b && x.u.epoch.d[v] == own))
    if fits { fits = gpu_in_loop(x.s, k, b, k.g.header.d[to]) && x.u.load.d[r] < 24 }
    if fits { x.u.load.d[r] += 1 } else { x.u.epoch.d[v] = own }
    return fits
}

// Blocks that would print nothing but their condition
fn msl_quiet(mut x: Msl, k: Gpu, m: Ir) {
    ints_fill(x.quiet, m.blk.n, 0)
    mut i = 0
    while i < k.g.order.n {
        let b = k.g.order.d[i]
        mut quiet = 1
        mut v = m.blk.first[b]
        let last = m.blk.last[b]
        while v != last {
            if x.how.d[v] >= MW_VAR() { quiet = 0 }
            v = m.ins.nx[v]
        }
        x.quiet.d[b] = quiet
        i += 1
    }
}

// ---- C types -----------------------------------------------------------------------------------------------------------------------
// 0 = most of the users decide
fn msl_fixed_type(m: Ir, r: GpuRange, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    if ty == T_F32() { return CT_FLOAT() }
    if ty == T_F64() { return CT_ULONG() }
    if op == O_ICMP() || op == O_FCMP() { return CT_BOOL() }
    let wide = ty == T_I64()
    let plus = if wide { CT_LONG() } else { CT_INT() }
    if op == O_PARAM() || op == O_SLOT() || op == O_ADDR() || op == O_SEXT() || op == O_SAR() || op == O_SDIV() || op == O_SREM() { return plus }
    if op == O_SMULH() || op == O_SMIN() || op == O_SMAX() || op == O_SEXT8() || op == O_SEXT16() { return plus }
    if (op >= O_SADDT() && op <= O_SMULT()) || op == O_FTOSI() { return plus }
    if op == O_ADD() || op == O_SUB() || op == O_MUL() || op == O_SHL() { return if gpu_get(r.calm, v) == 1 { plus } else { plus + 1 } }
    if op == O_SHR() || op == O_ROR() || op == O_UDIV() || op == O_UREM() || op == O_UMULH() || op == O_UMIN() || op == O_UMAX() { return plus + 1 }
    if op == O_NEG() || op == O_BSWAP() || op == O_RBIT() || op == O_ABS() { return plus + 1 }
    if (op >= O_UADDT() && op <= O_UMULT()) || op == O_FTOUI() { return plus + 1 }
    return 0
}

fn msl_vote(mut x: Msl, u: int, n: int) { if u >= 0 { x.work.d[u] += n } }

fn msl_votes(mut x: Msl, r: GpuRange, m: Ir, v: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let cond = m.ins.k[v] & 255
    if op == O_ICMP() && cond > C_NE() {
        msl_vote(x, a, if cond >= C_ULT() { 0 - 2 } else { 2 })
        msl_vote(x, b, if cond >= C_ULT() { 0 - 2 } else { 2 })
        return
    }
    let t = msl_fixed_type(m, r, v)
    if op == O_SEXT() || op == O_SITOF() { msl_vote(x, a, 2) }
    if op == O_ZEXT() || op == O_UITOF() { msl_vote(x, a, 0 - 2) }
    if (op >= O_ADD() && op <= O_SMULH()) || (op >= O_UMULH() && op <= O_UMAX()) || (op >= O_SADDT() && op <= O_UMULT()) {
        if op < O_AND() || op > O_XOR() {
            msl_vote(x, a, if ct_signed(t) { 1 } else { 0 - 1 })
            if op != O_SHL() && op != O_SHR() && op != O_SAR() && op != O_ROR() { msl_vote(x, b, if ct_signed(t) { 1 } else { 0 - 1 }) }
        }
    }
}

// Is every operand of v that carries its value a condition, or 0 or 1?
fn msl_all_bool(x: Msl, m: Ir, v: int) -> bool {
    let n = n_uses(m, v)
    mut i = b2i(m.ins.op[v] == O_SELECT())
    while i < n {
        let u = use_at(m, v, i)
        let number = m.ins.op[u] == O_CONST() && (m.ins.x[u] == 0 || m.ins.x[u] == 1)
        if !number && x.ty.d[u] != CT_BOOL() { return false }
        i += 1
    }
    return true
}

fn msl_types(mut x: Msl, r: GpuRange, k: Gpu, m: Ir) {
    ints_fill(x.ty, m.ins.n, 0)
    ints_fill(x.work, m.ins.n, 0)
    mut i = 0
    while i < k.g.order.n {
        mut v = m.blk.first[k.g.order.d[i]]
        while v >= 0 {
            let op = m.ins.op[v]
            if m.ins.ty[v] != T_NONE() { x.ty.d[v] = msl_fixed_type(m, r, v) }
            msl_votes(x, r, m, v)
            // To begin with, everything that could be a condition is one
            if m.ins.ty[v] == T_I32() && (op == O_PHI() || op == O_SELECT() || (op >= O_AND() && op <= O_XOR())) { x.ty.d[v] = CT_BOOL() }
            v = m.ins.nx[v]
        }
        i += 1
    }
    msl_conditions(x, k, m)
    i = 0
    while i < k.g.order.n {
        mut w = m.blk.first[k.g.order.d[i]]
        while w >= 0 {
            if x.ty.d[w] == 0 && m.ins.ty[w] != T_NONE() { x.ty.d[w] = msl_chosen_type(x, m, w) }
            w = m.ins.nx[w]
        }
        i += 1
    }
    msl_axes(x, k, m)
    msl_lazy(x, k, m)
}

fn msl_conditions(mut x: Msl, k: Gpu, m: Ir) {
    mut again = true
    mut rounds = 0
    while again {
        again = false
        rounds += 1
        mut i = 0
        while i < k.g.order.n {
            mut v = m.blk.first[k.g.order.d[i]]
            while v >= 0 {
                let op = m.ins.op[v]
                if x.ty.d[v] == CT_BOOL() && op != O_ICMP() && op != O_FCMP() {
                    if rounds > 20 || !msl_all_bool(x, m, v) {
                        x.ty.d[v] = 0
                        again = true
                    }
                }
                v = m.ins.nx[v]
            }
            i += 1
        }
    }
}

fn msl_chosen_type(x: Msl, m: Ir, v: int) -> int {
    let plus = if m.ins.ty[v] == T_I64() { CT_LONG() } else { CT_INT() }
    let votes = x.work.d[v]
    if votes != 0 { return if votes > 0 { plus } else { plus + 1 } }
    let op = m.ins.op[v]
    if op == O_PHI() || op == O_SELECT() || (op >= O_AND() && op <= O_XOR()) || op == O_NOT() {
        mut i = b2i(op == O_SELECT())
        while i < n_uses(m, v) {
            let t = x.ty.d[use_at(m, v, i)]
            if t == plus || t == plus + 1 { return t }
            i += 1
        }
    }
    return plus
}

// x, y and z have the type that most of their narrow copies want
fn msl_axes(mut x: Msl, k: Gpu, m: Ir) {
    ints_fill(x.axis, 3, 0)
    mut round = 0
    while round < 2 {
        mut i = 0
        while i < k.g.order.n {
            mut v = m.blk.first[k.g.order.d[i]]
            while v >= 0 {
                if m.ins.op[v] == O_TRUNC() {
                    let a = m.ins.a[v]
                    if m.ins.op[a] == O_PARAM() && m.ins.x[a] < 3 {
                        let j = m.ins.x[a]
                        if round == 0 { x.axis.d[j] += x.work.d[v] } else { x.ty.d[v] = if x.axis.d[j] == 2 { CT_INT() } else { CT_UINT() } }
                    }
                }
                v = m.ins.nx[v]
            }
            i += 1
        }
        if round == 0 { for j2 in irange(0, 3) { x.axis.d[j2] = if x.axis.d[j2] > 0 { 2 } else { 0 } } }
        round += 1
    }
}

// Results of fmin and fmax that only go into operations which take tiny numbers as zero need not be made zero before
fn msl_lazy(mut x: Msl, k: Gpu, m: Ir) {
    ints_fill(x.lazy, m.ins.n, 1)
    mut i = 0
    while i < k.g.order.n {
        mut v = m.blk.first[k.g.order.d[i]]
        while v >= 0 {
            let op = m.ins.op[v]
            let fine = (op >= O_FADD() && op <= O_FMAX()) || (op >= O_FSQRT() && op <= O_FNMA()) || op == O_FCMP() || op == O_FTOSI() || op == O_FTOUI() || op == O_CALLX()
            if !fine {
                mut j = 0
                while j < n_uses(m, v) {
                    let u = use_at(m, v, j)
                    if u >= 0 { x.lazy.d[u] = 0 }
                    j += 1
                }
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// ---- slots and data -----------------------------------------------------------------------------------------------------------------
fn msl_area_new(mut x: Msl, kind: int, bytes: int, dat: int) -> int {
    ints_push(x.area.kind, kind)
    ints_push(x.area.fmt, 0 - 2)
    ints_push(x.area.dat, dat)
    return ints_push(x.area.bytes, bytes)
}

fn msl_areas(mut x: Msl, mut k: Gpu, m: Ir) {
    x.area.kind.n = 0
    x.area.fmt.n = 0
    x.area.bytes.n = 0
    x.area.dat.n = 0
    x.area.pool = 0 - 1
    ints_fill(x.area.of, m.ins.n, 0 - 1)
    ints_fill(x.area.base, m.ins.n, 0)
    mut i = 0
    while i < k.g.order.n {
        mut v = m.blk.first[k.g.order.d[i]]
        while v >= 0 {
            if m.ins.op[v] == O_SLOT() { msl_slot(x, k, m, v) }
            if m.ins.op[v] == O_ADDR() { msl_data(x, k, m, v) }
            v = m.ins.nx[v]
        }
        i += 1
    }
    if x.area.kind.n == 0 { return }
    i = 0
    while i < k.g.order.n {
        mut w = m.blk.first[k.g.order.d[i]]
        while w >= 0 {
            msl_area_uses(x, k, m, w)
            w = m.ins.nx[w]
        }
        i += 1
    }
    for a in irange(0, x.area.fmt.n) {
        let f = x.area.fmt.d[a]
        if f == 0 - 2 { x.area.fmt.d[a] = 0 - 1 }
        if f >= 0 { if x.area.bytes.d[a] % ct_size(f) != 0 { x.area.fmt.d[a] = 0 - 1 } }
    }
    if x.area.pool >= 0 { msl_pool(x, k, m) }
}

// The slots of one group share an array of bytes; one that stands alone may become an array of numbers
fn msl_slot(mut x: Msl, k: Gpu, m: Ir, v: int) {
    let g = gpu_group(k, v)
    let bytes = (max2(m.ins.x[v], 1) + 15) & (0 - 16)
    if x.area.of.d[g] < 0 {
        x.area.of.d[g] = msl_area_new(x, GS_SLOT(), 0, 0 - 1)
        x.area.of.d[v] = x.area.of.d[g]
        x.area.bytes.d[x.area.of.d[v]] = if g == v { max2(m.ins.x[v], 1) } else { bytes }
        return
    }
    let a = x.area.of.d[g]
    x.area.of.d[v] = a
    x.area.fmt.d[a] = 0 - 1
    x.area.base.d[v] = (x.area.bytes.d[a] + 15) & (0 - 16)
    x.area.bytes.d[a] = x.area.base.d[v] + bytes
}

fn msl_data(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    mut d = 0
    while d < m.dat.name.n && m.dat.name.d[d] != m.ins.x[v] { d += 1 }
    if d == m.dat.name.n {
        gpu_fail_name(k, m, v, "the address of ", m.ins.x[v], " cannot be used in a kernel; only numbers that never change can")
        return
    }
    if m.dat.mode.d[d] != 0 || m.dat.nrel.d[d] != 0 {
        gpu_fail_name(k, m, v, "the variable ", m.ins.x[v], " can change or holds addresses; hand its values to the kernel")
        return
    }
    for a in irange(0, x.area.dat.n) {
        if x.area.dat.d[a] == d {
            x.area.of.d[v] = a
            return
        }
    }
    x.area.of.d[v] = msl_area_new(x, GS_DATA(), m.dat.size.d[d], d)
}

fn msl_area_raw(mut x: Msl, u: int) {
    let a = gpu_get(x.area.of, u)
    if a >= 0 { x.area.fmt.d[a] = 0 - 1 }
}

fn msl_area_uses(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let op = m.ins.op[v]
    let plain = op == O_LOAD() || op == O_STORE()
    let atomic = op >= O_ALOAD() && op <= O_ACAS()
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        let u = use_at(m, v, i)
        if u >= 0 {
            let space = gpu_get(k.kind, u)
            if space == GS_DATA() && k.root.d[u] < 0 { x.area.pool = 0 }
            if (op == O_STORE() && i == 2 || atomic && i > 0) && space > GS_PLAIN() { gpu_fail(k, m, v, "the address of a local value or a constant is stored in memory; store its index") }
            if m.ins.op[u] == O_SLOT() || m.ins.op[u] == O_ADDR() {
                if i > 0 || !(plain || atomic) { msl_area_raw(x, u) } else { msl_area_access(x, m, v, u, plain) }
            }
            if space == GS_DATA() && i == 0 && (op == O_STORE() || op == O_MCOPY() || op == O_MFILL() || atomic) { gpu_fail(k, m, v, "a constant is changed; copy it into a variable of the kernel") }
        }
        i += 1
    }
}

// All accesses of one array have to look at the same kind of elements
fn msl_area_access(mut x: Msl, m: Ir, v: int, u: int, plain: bool) {
    let a = x.area.of.d[u]
    mut f = if msl_wide_result(m, v) { M_I64() } else { M_I32() }
    mut fits = true
    if plain {
        f = m.ins.k[v] & 15
        if f > M_F64() { return }
        let size = ct_size(f)
        fits = (m.ins.b[v] < 0 || (1 << ((m.ins.k[v] >> 4) & 15)) == size) && (m.ins.x[v] & (size - 1)) == 0
    }
    let old = x.area.fmt.d[a]
    if old == 0 - 2 && fits {
        x.area.fmt.d[a] = f
    } else if !fits || old != f && !(old >= M_U32() && old <= M_I32() && f >= M_U32() && f <= M_I32()) {
        x.area.fmt.d[a] = 0 - 1
    }
}
fn msl_wide_result(m: Ir, v: int) -> bool { return m.ins.op[v] >= O_ALOAD() && msl_atomic_wide(m, v) }

// Addresses of several constants meet: all of them go into one array
fn msl_pool(mut x: Msl, k: Gpu, m: Ir) {
    mut bytes = 0
    ints_fill(x.work, x.area.kind.n, 0)
    for a in irange(0, x.area.kind.n) {
        if x.area.kind.d[a] == GS_DATA() {
            x.work.d[a] = bytes
            bytes += (x.area.bytes.d[a] + 15) & (0 - 16)
            x.area.kind.d[a] = 0 - GS_DATA()
        }
    }
    mut i = 0
    let pool = msl_area_new(x, GS_DATA(), bytes, 0 - 1)
    x.area.fmt.d[pool] = 0 - 1
    x.area.pool = pool
    while i < k.g.order.n {
        mut v = m.blk.first[k.g.order.d[i]]
        while v >= 0 {
            if m.ins.op[v] == O_ADDR() {
                x.area.base.d[v] = x.work.d[x.area.of.d[v]]
                x.area.of.d[v] = pool
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// ---- statements ---------------------------------------------------------------------------------------------------------------------
fn msl_site(mut x: Msl, site: int) -> int {
    let near = site >= 0 && site < 1048576
    if near {
        let old = gpu_get(x.local, site)
        if old >= 0 { return old }
        gpu_set(x.local, site, x.sites.n)
    } else {
        for i in irange(0, x.sites.n) { if x.sites.d[i] == site { return i } }
    }
    return ints_push(x.sites, site)
}

// An operand of a failed check with 64 bits
fn msl_wide(mut x: Msl, mut k: Gpu, m: Ir, u: int, unsigned: bool) {
    if m.ins.ty[u] == T_I64() || m.ins.op[u] == O_CONST() && !unsigned {
        mx(x, k, m, u, CT_ULONG(), 0)
        return
    }
    put_str(x.o, "ulong(")
    mx(x, k, m, u, if unsigned { CT_UINT() } else { CT_INT() }, 0)
    put(x.o, 41)
}

// "{ fail(...); return; }"
fn msl_fail(mut x: Msl, mut k: Gpu, m: Ir, site: int, a: int, b: int, unsigned: bool) {
    msl_need(x, MH_FAIL())
    put_str(x.o, "{ fail(e, g, ")
    put_int(x.o, msl_site(x, site))
    put_str(x.o, ", ")
    if a < 0 { put_str(x.o, "0ul, 0ul") } else {
        msl_wide(x, k, m, a, unsigned)
        put_str(x.o, ", ")
        msl_wide(x, k, m, b, unsigned)
    }
    put_str(x.o, "); return; }")
    put(x.o, 10)
}

fn msl_check(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let c = m.ins.a[v]
    msl_line(x)
    put_str(x.o, "if (")
    mx_not(x, k, m, c, 0)
    put_str(x.o, ") ")
    if m.ins.op[c] == O_ICMP() {
        msl_fail(x, k, m, m.ins.x[v], m.ins.a[c], m.ins.b[c], (m.ins.k[c] & 255) >= C_ULT())
    } else {
        msl_fail(x, k, m, m.ins.x[v], 0 - 1, 0 - 1, false)
    }
}

// What is known about a number that is an operand of an index check: 0 = it needs 64 bits, 1 = an int, 2 = an int that is
// not negative, 3 = a uint
fn msl_narrow(m: Ir, u: int, positive: bool) -> int {
    let op = m.ins.op[u]
    if op == O_CONST() {
        let n = m.ins.x[u]
        if n < 0 - 2147483648 || n > 4294967295 { return 0 }
        return if n < 0 { 1 } else if n < 2147483648 { 2 } else { 3 }
    }
    if op == O_SEXT() { return if positive { 2 } else { 1 } }
    return if op == O_ZEXT() { 3 } else { 0 }
}

fn msl_low(mut x: Msl, mut k: Gpu, m: Ir, u: int) { mx(x, k, m, if m.ins.op[u] == O_CONST() { u } else { m.ins.a[u] }, CT_UINT(), 9) }

fn msl_check_index(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let i = m.ins.a[v]
    let n = m.ins.b[v]
    let p = msl_narrow(m, i, (m.ins.k[v] & 2) != 0)
    let q = msl_narrow(m, n, (m.ins.k[v] & 1) != 0)
    msl_line(x)
    put_str(x.o, "if (")
    // One comparison without signs is enough when the length cannot be negative
    if p > 0 && (q == 2 || (q == 3 && p > 1)) {
        msl_low(x, k, m, i)
        put_str(x.o, " >= ")
        msl_low(x, k, m, n)
    } else if (m.ins.k[v] & 1) != 0 || q > 1 {
        mx(x, k, m, i, CT_ULONG(), 9)
        put_str(x.o, " >= ")
        mx(x, k, m, n, CT_ULONG(), 9)
    } else {
        mx(x, k, m, i, CT_LONG(), 9)
        put_str(x.o, " < 0 || ")
        mx(x, k, m, i, CT_LONG(), 9)
        put_str(x.o, " >= ")
        mx(x, k, m, n, CT_LONG(), 9)
    }
    put_str(x.o, ") ")
    msl_fail(x, k, m, m.ins.x[v], i, n, false)
}

fn msl_checked(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let op = m.ins.op[v]
    let t = msl_fixed_checked(m, v)
    let kind = (op - O_SADDT()) % 3
    msl_need(x, if kind == 0 { MH_ADD() } else if kind == 1 { MH_SUB() } else { MH_MUL() })
    if x.at.dry == 1 {
        if x.first.d[v] < 0 { x.first.d[v] = x.at.node }
    } else if x.id.d[v] < 0 {
        msl_declare(x, v)
    }
    msl_line(x)
    put_str(x.o, if kind == 0 { "if (!add_fits(" } else if kind == 1 { "if (!sub_fits(" } else { "if (!mul_fits(" })
    mx(x, k, m, m.ins.a[v], t, 0)
    put_str(x.o, ", ")
    mx(x, k, m, m.ins.b[v], t, 0)
    put_str(x.o, ", ")
    msl_name(x, v)
    put_str(x.o, ")) ")
    msl_fail(x, k, m, m.ins.x[v], m.ins.a[v], m.ins.b[v], op >= O_UADDT())
}
fn msl_fixed_checked(m: Ir, v: int) -> int {
    let plus = if m.ins.ty[v] == T_I64() { CT_LONG() } else { CT_INT() }
    return plus + b2i(m.ins.op[v] >= O_UADDT())
}

// The next number for a name. i8, u32 and so on are types
fn msl_number(mut x: Msl) {
    x.at.count += 1
    let n = x.at.count
    if n == 8 || n == 16 || n == 32 || n == 64 { x.at.count += 1 }
}

fn msl_declare(mut x: Msl, v: int) {
    msl_number(x)
    x.id.d[v] = x.at.count
    msl_line(x)
    put_str(x.o, ct_name(x.ty.d[v]))
    put(x.o, 32)
    msl_name(x, v)
    msl_done(x)
}

fn msl_store(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let value = m.ins.c[v]
    mut f = m.ins.k[v] & 15
    if f > M_F64() {
        gpu_fail(k, m, v, "a vector in a kernel; the lowering for the GPU works with single numbers")
        return
    }
    if gpu_get(k.kind, m.ins.a[v]) == GS_ENV() {
        gpu_fail(k, m, v, "a kernel changes a captured number; write to memory that is handed in")
        return
    }
    f = msl_format(x, k, m, m.ins.a[v], f)
    let a = MslAccess { base: m.ins.a[v], index: m.ins.b[v], shift: (m.ins.k[v] >> 4) & 15, offset: m.ins.x[v], fmt: f }
    msl_line(x)
    mx_place(x, k, m, v, a)
    put_str(x.o, " = ")
    if f == M_F16() {
        put_str(x.o, "half(")
        mx(x, k, m, value, CT_FLOAT(), 0)
        put(x.o, 41)
    } else if f == M_BF16() {
        msl_need(x, MH_BF16())
        put_str(x.o, "bf16_of(")
        mx(x, k, m, value, CT_FLOAT(), 0)
        put(x.o, 41)
    } else {
        mx(x, k, m, value, if f == M_F32() { CT_FLOAT() } else { CT_ANY() }, 0)
    }
    msl_done(x)
}

// mcopy and mfill between two kinds of memory: letters d, t, c in the name of the function
fn msl_letter(k: Gpu, u: int) -> int {
    let space = gpu_get(k.kind, u)
    if space == GS_SLOT() { return 1 }
    if space == GS_DATA() || space == GS_ENV() { return 2 }
    return 0
}

fn msl_block(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let copy = m.ins.op[v] == O_MCOPY()
    let to = msl_letter(k, m.ins.a[v])
    if gpu_get(k.kind, m.ins.a[v]) == GS_MIX() || copy && gpu_get(k.kind, m.ins.b[v]) == GS_MIX() || to == 2 {
        gpu_fail(k, m, v, "a block is copied whose memory is not known, or into constants; copy in both branches")
        return
    }
    let from = if copy { msl_letter(k, m.ins.b[v]) } else { 0 }
    msl_need(x, if copy { MH_COPIES() << (to * 3 + from) } else { MH_FILL() << to })
    msl_line(x)
    put_str(x.o, if copy { "copy_" } else { "fill_" })
    put(x.o, if to == 0 { 100 } else { 116 })
    if copy { put(x.o, if from == 0 { 100 } else if from == 1 { 116 } else { 99 }) }
    put(x.o, 40)
    mx_bytes(x, k, m, m.ins.a[v])
    put_str(x.o, ", ")
    if copy { mx_bytes(x, k, m, m.ins.b[v]) } else {
        put_str(x.o, "u8(")
        mx(x, k, m, m.ins.b[v], CT_ANY(), 0)
        put(x.o, 41)
    }
    put_str(x.o, ", ")
    mx(x, k, m, m.ins.c[v], CT_LONG(), 0)
    put(x.o, 41)
    msl_done(x)
}

// ---- atomics -----------------------------------------------------------------------------------------------------------------------
fn msl_atomic(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let space = gpu_get(k.kind, m.ins.a[v])
    if space == GS_SLOT() {
        msl_ordinary(x, k, m, v)
        return
    }
    if space != GS_PLAIN() {
        gpu_fail(k, m, v, "an atomic operation needs memory that is handed to the kernel")
        return
    }
    let op = m.ins.op[v]
    let result = x.how.d[v] == MW_VAR()
    let wide = msl_atomic_wide(m, v)
    if wide && (result || op == O_ASWAP() || op == O_ACAS() || op == O_ASTORE()) {
        gpu_fail(k, m, v, "this GPU changes 64 bits at once only without giving the old value back; use 32 bits, or do not read the result")
        return
    }
    if result { msl_set(x, v) } else { msl_line(x) }
    let t = if result { x.ty.d[v] } else if x.ty.d[m.ins.b[v]] == CT_UINT() || wide { CT_UINT() } else { CT_INT() }
    if wide {
        msl_need(x, MH_WIDE())
        put_str(x.o, if op == O_AADD() { "add_wide(" } else if op == O_AAND() { "and_wide(" } else if op == O_AOR() { "or_wide(" } else { "xor_wide(" })
    } else if op == O_ACAS() {
        msl_need(x, MH_CAS())
        put_str(x.o, "cas(")
    } else {
        put_str(x.o, if op == O_ASWAP() { "atomic_exchange" } else if op == O_ALOAD() { "atomic_load" } else if op == O_ASTORE() { "atomic_store" } else { "atomic_fetch_" })
        if op >= O_AADD() && op <= O_AXOR() { put_str(x.o, if op == O_AADD() { "add" } else if op == O_AAND() { "and" } else if op == O_AOR() { "or" } else { "xor" }) }
        put_str(x.o, "_explicit(")
    }
    put_str(x.o, if t == CT_UINT() { "(device atomic_uint*)" } else { "(device atomic_int*)" })
    msl_atomic_address(x, k, m, v)
    if op != O_ALOAD() {
        put_str(x.o, ", ")
        mx(x, k, m, m.ins.b[v], if wide { CT_ULONG() } else { t }, 0)
    }
    if op == O_ACAS() {
        put_str(x.o, ", ")
        mx(x, k, m, m.ins.c[v], t, 0)
    }
    put_str(x.o, if wide || op == O_ACAS() { ")" } else { ", memory_order_relaxed)" })
    msl_done(x)
}

// base + index * 4 is written as the place of an element
fn msl_atomic_address(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let u = m.ins.a[v]
    let f = if msl_atomic_wide(m, v) { M_I64() } else { M_I32() }
    if m.ins.op[u] == O_ADD() && x.how.d[u] == MW_EXPR() {
        if msl_atomic_element(x, k, m, v, m.ins.a[u], m.ins.b[u], f) { return }
        if msl_atomic_element(x, k, m, v, m.ins.b[u], m.ins.a[u], f) { return }
    }
    let field = msl_field_of(x, k, m, u) >= 0
    if !field { put(x.o, 40) }
    mx_address(x, k, m, u, 0)
    if !field { put(x.o, 41) }
}

fn msl_atomic_element(mut x: Msl, mut k: Gpu, m: Ir, v: int, base: int, far: int, f: int) -> bool {
    let g = msl_field_of(x, k, m, base)
    if g < 0 || x.how.d[far] != MW_EXPR() { return false }
    if x.field.ptr.d[g] == 0 { return false }
    if m.ins.op[far] == O_CONST() {
        if (m.ins.x[far] & (ct_size(f) - 1)) != 0 { return false }
        put(x.o, 38)
        mx_place(x, k, m, v, MslAccess { base: base, index: 0 - 1, shift: 0, offset: m.ins.x[far], fmt: msl_format(x, k, m, base, f) })
        return true
    }
    mut i = far
    // A product of 32 bits that cannot overflow
    if m.ins.op[i] == O_SEXT() { i = m.ins.a[i] }
    let op = m.ins.op[i]
    if x.how.d[i] != MW_EXPR() || (op != O_SHL() && op != O_MUL()) || (i != far && x.ty.d[i] != CT_INT()) { return false }
    let c = m.ins.b[i]
    if m.ins.op[c] != O_CONST() { return false }
    let size = if op == O_SHL() { 1 << (m.ins.x[c] & 63) } else { m.ins.x[c] }
    if size != ct_size(f) { return false }
    put(x.o, 38)
    mx_place(x, k, m, v, MslAccess { base: base, index: m.ins.a[i], shift: if size == 4 { 2 } else { 3 }, offset: 0, fmt: msl_format(x, k, m, base, f) })
    return true
}

// Nobody else sees a slot
fn msl_ordinary(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let op = m.ins.op[v]
    let wide = msl_atomic_wide(m, v)
    let f = msl_format(x, k, m, m.ins.a[v], if wide { M_I64() } else { M_I32() })
    let a = MslAccess { base: m.ins.a[v], index: 0 - 1, shift: 0, offset: 0, fmt: f }
    let t = if wide { CT_ULONG() } else { CT_UINT() }
    if x.how.d[v] == MW_VAR() {
        msl_set(x, v)
        put_str(x.o, ct_name(x.ty.d[v]))
        put(x.o, 40)
        mx_place(x, k, m, v, a)
        put(x.o, 41)
        msl_done(x)
    }
    if op == O_ALOAD() { return }
    msl_line(x)
    if op == O_ACAS() {
        put_str(x.o, "if (")
        put_str(x.o, ct_name(t))
        put(x.o, 40)
        mx_place(x, k, m, v, a)
        put_str(x.o, ") == ")
        mx(x, k, m, m.ins.b[v], t, 8)
        put_str(x.o, ") ")
    }
    mx_place(x, k, m, v, a)
    put_str(x.o, " = ")
    if op >= O_AADD() && op <= O_AXOR() {
        put_str(x.o, ct_name(t))
        put(x.o, 40)
        mx_place(x, k, m, v, a)
        put_str(x.o, if op == O_AADD() { ") + " } else if op == O_AAND() { ") & " } else if op == O_AOR() { ") | " } else { ") ^ " })
    }
    mx(x, k, m, if op == O_ACAS() { m.ins.c[v] } else { m.ins.b[v] }, t, 12)
    msl_done(x)
}

fn msl_statement(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let op = m.ins.op[v]
    let how = x.how.d[v]
    if how < MW_VAR() || op == O_PHI() || op == O_PREFETCH() || op == O_EXTENT() { return }
    if op == O_STORE() {
        msl_store(x, k, m, v)
    } else if op == O_CHK() {
        msl_check(x, k, m, v)
    } else if op == O_CHKIDX() {
        msl_check_index(x, k, m, v)
    } else if op >= O_SADDT() && op <= O_UMULT() {
        msl_checked(x, k, m, v)
    } else if op == O_MCOPY() || op == O_MFILL() {
        msl_block(x, k, m, v)
    } else if op == O_FENCE() {
        msl_line(x)
        put_str(x.o, "atomic_thread_fence(mem_flags::mem_device, memory_order_seq_cst, thread_scope_device)")
        msl_done(x)
    } else if op >= O_ALOAD() && op <= O_ACAS() {
        msl_atomic(x, k, m, v)
    } else if op >= O_VSPLAT() {
        gpu_fail(k, m, v, "a vector in a kernel; the lowering for the GPU works with single numbers")
    } else if op == O_CALLX() && gpu_is_wg(m, v) >= 4 {
        let wg = gpu_is_wg(m, v)
        if wg == 4 {
            msl_line(x)
            put_str(x.o, "threadgroup_barrier(mem_flags::mem_threadgroup)")
            msl_done(x)
        } else if wg == 6 {
            let at = m.ins.a[v]
            msl_line(x)
            put_str(x.o, "rt_wg[(uint)(")
            mx(x, k, m, m.pool.d[at], CT_INT(), 0)
            put_str(x.o, ") & 4095u] = ")
            mx(x, k, m, m.pool.d[at + 1], CT_FLOAT(), 0)
            msl_done(x)
        } else if wg == 8 {
            let at = m.ins.a[v]
            msl_line(x)
            put_str(x.o, "rt_wg[(uint)(")
            mx(x, k, m, m.pool.d[at], CT_INT(), 0)
            put_str(x.o, ") & 4095u] = as_type<f32>((i32)(")
            mx(x, k, m, m.pool.d[at + 1], CT_INT(), 0)
            put_str(x.o, "))")
            msl_done(x)
        } else {
            msl_set(x, v)
            x.how.d[v] = MW_EXPR()
            mx(x, k, m, v, CT_ANY(), 0)
            x.how.d[v] = MW_VAR()
            msl_done(x)
        }
    } else if op >= O_CALL() && (op != O_CALLX() || how != MW_VAR() || ((m.ins.k[v] & A_PURE()) == 0 && gpu_is_wg(m, v) == 0)) {
        if op == O_CALLX() { gpu_fail_name(k, m, v, "the function ", m.ins.x[v], " cannot run on a GPU; call it outside of the loop") } else { gpu_fail(k, m, v, "a call that could not be expanded; a kernel has no functions") }
    } else {
        // The value itself, not its name
        msl_set(x, v)
        x.how.d[v] = MW_EXPR()
        mx(x, k, m, v, CT_ANY(), 0)
        x.how.d[v] = MW_VAR()
        msl_done(x)
    }
}

// ---- values for phis -----------------------------------------------------------------------------------------------------------------
// The phis of block `to` that the text of value u names, one after the other in x.list
fn msl_reads(mut x: Msl, m: Ir, u: int, to: int) {
    let op = m.ins.op[u]
    if op == O_PHI() && m.ins.blk[u] == to {
        ints_push(x.list, u)
        return
    }
    if x.how.d[u] != MW_EXPR() || op == O_CONST() || op == O_PARAM() { return }
    let n = n_uses(m, u)
    mut i = 0
    while i < n {
        let w = use_at(m, u, i)
        if w >= 0 { msl_reads(x, m, w, to) }
        i += 1
    }
}

// All phis of a block get their values at once: a variable is not written before the others have read it
fn msl_moves(mut x: Msl, mut k: Gpu, m: Ir, by: int, to: int) {
    x.work.n = 0                        // phi, value, start and end of its reads
    x.list.n = 0
    mut v = m.blk.first[to]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        let u = gpu_phi_value(m, v, by)
        if u != v && m.ins.op[u] != O_UNDEF() && x.how.d[v] == MW_VAR() {
            ints_push(x.work, v)
            ints_push(x.work, u)
            ints_push(x.work, x.list.n)
            msl_reads(x, m, u, to)
            ints_push(x.work, x.list.n)
        }
        v = m.ins.nx[v]
    }
    mut i = 0
    while i < x.work.n {
        msl_wait(x, i, 1)
        i += 4
    }
    mut left = x.work.n / 4
    while left > 0 {
        mut some = false
        mut any = 0 - 1
        i = 0
        while i < x.work.n {
            let p = x.work.d[i]
            if p >= 0 {
                if x.waits.d[p] <= 0 {
                    // The others go on reading the copy, if there is one
                    let copy = x.temp.d[p]
                    x.temp.d[p] = 0 - 1
                    msl_set(x, p)
                    x.temp.d[p] = copy
                    mx(x, k, m, x.work.d[i + 1], x.ty.d[p], 0)
                    msl_done(x)
                    msl_wait(x, i, 0 - 1)
                    x.work.d[i] = 0 - 1
                    left -= 1
                    some = true
                } else {
                    any = p
                }
            }
            i += 4
        }
        if left > 0 && !some { msl_rescue(x, any) }
    }
    v = m.blk.first[to]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        x.temp.d[v] = 0 - 1
        x.waits.d[v] = 0
        v = m.ins.nx[v]
    }
}

fn msl_wait(mut x: Msl, at: int, n: int) {
    mut i = x.work.d[at + 2]
    while i < x.work.d[at + 3] {
        if x.list.d[i] != x.work.d[at] { x.waits.d[x.list.d[i]] += n }
        i += 1
    }
}

// They wait for each other: the old value of one goes into a variable of its own
fn msl_rescue(mut x: Msl, p: int) {
    msl_line(x)
    put_str(x.o, ct_name(x.ty.d[p]))
    put_str(x.o, " t")
    msl_number(x)
    put_int(x.o, x.at.count)
    put_str(x.o, " = ")
    msl_name(x, p)
    msl_done(x)
    x.temp.d[p] = x.at.count
    x.waits.d[p] = 0
}

// ---- nested text -----------------------------------------------------------------------------------------------------------------------
fn msl_list(mut x: Msl, mut k: Gpu, m: Ir, l: int, from: int) {
    mut v = from
    mut count = 0
    mut last = 0 - 1
    while v >= 0 && k.bad == 0 {
        let before = x.o.n
        x.at.cur = x.frame.d[l]
        x.at.node = v
        if x.at.dry == 0 { msl_hoisted(x, v) }
        msl_node(x, k, m, v)
        if x.o.n > before {
            if x.at.dry == 1 { x.shown.d[v] = 1 }
            count += 1
            last = v
        }
        v = x.s.x.nx.d[v]
    }
    if x.at.dry == 1 {
        x.lines.d[l] = count
        x.solo.d[l] = if count == 1 { last } else { 0 - 1 }
    }
}

fn msl_hoisted(mut x: Msl, v: int) {
    mut u = gpu_get(x.hoist, v)
    while u >= 0 {
        msl_declare(x, u)
        u = x.near.d[u]
    }
}

fn msl_flag_name(mut x: Msl, node: int, flag: int) {
    put_str(x.o, if flag == GX_FLAG_LEAVE() { "out" } else { "again" })
    put_int(x.o, node)
}
fn msl_flag(mut x: Msl, node: int, flag: int) {
    if (x.s.x.flag.d[node] & flag) == 0 { return }
    msl_line(x)
    put_str(x.o, "bool ")
    msl_flag_name(x, node, flag)
    put_str(x.o, " = false")
    msl_done(x)
}

fn msl_word(mut x: Msl, what: str) {
    msl_line(x)
    put_str(x.o, what)
    put(x.o, 10)
}

fn msl_node(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let op = x.s.x.op.d[v]
    let a = x.s.x.a.d[v]
    let b = x.s.x.b.d[v]
    if op == GX_CODE() {
        mut i = m.blk.first[a]
        while i >= 0 && k.bad == 0 {
            if (op_flags(m, i) & OF_TERM()) == 0 { msl_statement(x, k, m, i) }
            i = m.ins.nx[i]
        }
    } else if op == GX_MOVE() {
        msl_moves(x, k, m, a, b)
    } else if op == GX_IF() {
        msl_if(x, k, m, v)
    } else if op == GX_LOOP() {
        msl_flag(x, v, GX_FLAG_LEAVE())
        msl_loop(x, k, m, v)
    } else if op == GX_ONCE() {
        msl_flag(x, v, GX_FLAG_LEAVE())
        // `continue` leaves a switch and the round of the loop around it, but only the end of a do
        let jumps = (x.s.x.flag.d[v] & GX_FLAG_JUMPS()) != 0
        msl_word(x, if jumps { "switch (0) { default: {" } else { "do {" })
        msl_inner(x, k, m, b)
        msl_word(x, if jumps { "} }" } else { "} while (false);" })
    } else if op == GX_PART() {
        msl_list(x, k, m, b, x.s.x.head.d[b])
    } else if op == GX_LEAVE() {
        if x.s.x.c.d[v] >= 0 {
            msl_line(x)
            msl_flag_name(x, b, x.s.x.c.d[v])
            put_str(x.o, " = true")
            msl_done(x)
        }
        msl_word(x, "break;")
    } else if op == GX_NEXT() {
        msl_word(x, "continue;")
    } else if op == GX_END() {
        if a < 0 { msl_word(x, "return;") } else {
            msl_line(x)
            msl_fail(x, k, m, m.ins.x[m.blk.last[a]], 0 - 1, 0 - 1, false)
        }
    } else if op == GX_GUARD() {
        msl_line(x)
        put_str(x.o, "if (")
        msl_flag_name(x, a, x.s.x.c.d[v])
        put_str(x.o, ") {")
        put(x.o, 10)
        msl_inner(x, k, m, b)
        msl_word(x, "}")
    }
}

fn msl_inner(mut x: Msl, mut k: Gpu, m: Ir, l: int) {
    x.at.tab += 1
    msl_list(x, k, m, l, x.s.x.head.d[l])
    x.at.tab -= 1
}

// The only node with text in a list if it is an `if`: "else if"
fn msl_only_if(x: Msl, l: int) -> int {
    mut v = x.solo.d[l]
    while v >= 0 && x.s.x.op.d[v] == GX_PART() {
        if gpu_get(x.hoist, v) >= 0 { return 0 - 1 }
        v = x.solo.d[x.s.x.b.d[v]]
    }
    if v < 0 { return 0 - 1 }
    if x.s.x.op.d[v] != GX_IF() || gpu_get(x.hoist, v) >= 0 { return 0 - 1 }
    return v
}

fn msl_if(mut x: Msl, mut k: Gpu, m: Ir, first: int) {
    let start = x.o.n
    mut v = first
    msl_line(x)
    while v >= 0 {
        let yes = x.s.x.b.d[v]
        let no = x.s.x.c.d[v]
        let cond = x.s.x.a.d[v]
        x.at.cur = x.frame.d[x.s.x.at.d[v]]
        x.at.node = v
        // The first pass does not know yet which arms are empty
        let empty = x.at.dry == 0 && x.lines.d[yes] == 0
        let other = if no < 0 { 0 } else if x.at.dry == 1 { 1 } else { x.lines.d[no] }
        if empty && other == 0 {
            if v == first { x.o.n = start } else {
                put_str(x.o, "{ }")
                put(x.o, 10)
            }
            return
        }
        put_str(x.o, "if (")
        mx_cond(x, k, m, if empty { gc_not(x.s, cond) } else { cond }, 0)
        put_str(x.o, ") {")
        put(x.o, 10)
        msl_inner(x, k, m, if empty { no } else { yes })
        msl_line(x)
        put(x.o, 125)
        if empty || other == 0 {
            put(x.o, 10)
            if x.at.dry == 1 && x.lines.d[yes] == 0 { x.o.n = start }
            return
        }
        put_str(x.o, " else ")
        v = if x.at.dry == 1 { 0 - 1 } else { msl_only_if(x, no) }
        if v < 0 {
            put(x.o, 123)
            put(x.o, 10)
            msl_inner(x, k, m, no)
            msl_word(x, "}")
            if x.at.dry == 1 && x.lines.d[yes] == 0 && x.lines.d[no] == 0 { x.o.n = start }
        }
    }
}

// for (;;), or while when the loop begins with its condition
fn msl_loop(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let l = x.s.x.b.d[v]
    mut i = x.s.x.head.d[l]
    while i >= 0 && x.shown.d[i] == 0 && gpu_get(x.hoist, i) < 0 { i = x.s.x.nx.d[i] }
    mut simple = i >= 0 && x.at.dry == 0
    if simple { simple = x.s.x.op.d[i] == GX_IF() && x.s.x.c.d[i] < 0 && gpu_get(x.hoist, i) < 0 }
    if simple {
        let j = x.solo.d[x.s.x.b.d[i]]
        simple = j >= 0
        if simple {
            // Out of the loop, or out of a kernel that has nothing left to do
            let op = x.s.x.op.d[j]
            simple = op == GX_LEAVE() && x.s.x.a.d[j] == v && x.s.x.c.d[j] < 0
            if op == GX_END() && x.s.x.a.d[j] < 0 { simple = gx_after(x.s.x, v, op, 0 - 1) }
        }
    }
    msl_line(x)
    if simple {
        put_str(x.o, "while (")
        x.at.cur = x.frame.d[l]
        mx_cond(x, k, m, gc_not(x.s, x.s.x.a.d[i]), 0)
        put_str(x.o, ") {")
    } else {
        put_str(x.o, "for (;;) {")
    }
    put(x.o, 10)
    x.at.tab += 1
    msl_flag(x, v, GX_FLAG_NEXT())
    msl_list(x, k, m, l, if simple { x.s.x.nx.d[i] } else { x.s.x.head.d[l] })
    x.at.tab -= 1
    msl_word(x, "}")
}

// ---- where variables are declared -------------------------------------------------------------------------------------------------------
fn msl_scopes(mut x: Msl) {
    x.frame.n = 0
    for l in irange(0, x.s.x.head.n) {
        let o = x.s.x.own.d[l]
        mut s = l
        // Lists are made after the ones around them, except the second arms, whose owners stay where they were
        if o >= 0 { if x.s.x.op.d[o] == GX_PART() { s = 0 - 1 } }
        ints_push(x.frame, s)
    }
    for l2 in irange(0, x.s.x.head.n) {
        mut s2 = l2
        while x.frame.d[s2] < 0 { s2 = x.s.x.at.d[x.s.x.own.d[s2]] }
        ints_push(x.work, s2)
    }
    for l3 in irange(0, x.s.x.head.n) { x.frame.d[l3] = x.work.d[l3] }
}

fn msl_pass(mut x: Msl, mut k: Gpu, m: Ir, dry: int) {
    x.at.dry = dry
    x.at.cur = 0
    x.at.node = 0
    x.at.tab = 1
    x.at.need = 0
    x.at.count = 0
    x.o.n = 0
    for i in irange(0, x.sites.n) { if x.sites.d[i] >= 0 && x.sites.d[i] < 1048576 { x.local.d[x.sites.d[i]] = 0 - 1 } }
    x.sites.n = 0
    msl_list(x, k, m, 0, x.s.x.head.d[0])
}

// A variable is declared where it gets its first value, or in front of the block that does this if others look at it as well
fn msl_hoists(mut x: Msl, k: Gpu, m: Ir) {
    ints_fill(x.hoist, x.s.x.op.n, 0 - 1)
    mut i = k.g.order.n - 1
    while i >= 0 {
        mut v = m.blk.last[k.g.order.d[i]]
        while v >= 0 {
            if x.first.d[v] >= 0 && x.how.d[v] == MW_VAR() {
                mut n = x.first.d[v]
                while x.frame.d[x.s.x.at.d[n]] != x.spot.d[v] { n = x.s.x.own.d[x.s.x.at.d[n]] }
                if n != x.first.d[v] {
                    x.near.d[v] = x.hoist.d[n]
                    x.hoist.d[n] = v
                }
            }
            v = m.ins.pv[v]
        }
        i -= 1
    }
}

fn msl_text(mut x: Msl, r: GpuRange, mut k: Gpu, mut m: Ir, mut o: Bytes) {
    if k.bad != 0 { return }
    gpu_unswitch(k, m)
    gpu_spaces(k, m)
    gpu_around(x.s, k)
    msl_fields(x, r, k, m)
    msl_ways(x, k, m)
    msl_types(x, r, k, m)
    msl_areas(x, k, m)
    msl_quiet(x, k, m)
    gpu_shape(x.s, k, m, x.quiet)
    if k.bad != 0 { return }
    x.work.n = 0
    msl_scopes(x)
    let n = m.ins.n
    ints_fill(x.id, n, 0 - 1)
    ints_fill(x.spot, n, 0 - 1)
    ints_fill(x.first, n, 0 - 1)
    ints_fill(x.near, n, 0 - 1)
    ints_fill(x.waits, n, 0)
    ints_fill(x.lines, x.s.x.head.n, 0)
    ints_fill(x.solo, x.s.x.head.n, 0 - 1)
    ints_fill(x.shown, x.s.x.op.n, 0)
    x.hoist.n = 0
    msl_pass(x, k, m, 1)
    if k.bad != 0 { return }
    msl_hoists(x, k, m)
    msl_pass(x, k, m, 0)
    if k.bad == 0 { msl_module(x, k, m, o) }
}
