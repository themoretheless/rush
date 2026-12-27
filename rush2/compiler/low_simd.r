// Lanes written by the author, simd<T, n>: several registers of 16 bytes, part 0 holds the first lanes. Spec 6.2.
//
// A mask, simd<bool, n>, is one byte for each lane, 0 or 255; so it has the same form for lanes of every size. A comparison makes lanes of ones
// that are as wide as the numbers, and they are narrowed to bytes; whoever needs them wide again gets those back (ms_known), and the bytes are never
// computed. Lanes behind the last one, when n is no multiple of a register, hold anything: whoever joins lanes leaves them out.
//
// What the vector unit cannot do goes lane by lane through the functions for single numbers (lane_each), so the meaning is the same.

struct SimdState {
    key: Ints, at: Ints, pool: Ints     // masks of this function: first register of the bytes; where the wide ones stand in pool: size of a lane, registers
}
fn simd_state() -> SimdState { return SimdState { key: ints_new(16), at: ints_new(16), pool: ints_new(64) } }
fn simd_begin(mut g: Low) { g.s.ext.lanes.key.n = 0 ; g.s.ext.lanes.at.n = 0 ; g.s.ext.lanes.pool.n = 0 }

fn is_lanes(f: Front, ty: int) -> bool { return f.ty.kind.d[ty_head(f.ty, ty)] == K_SIMD() }
fn lane_ty(f: Front, ty: int) -> int { return ty_head(f.ty, f.ty.a.d[ty_head(f.ty, ty)]) }
fn lane_n(f: Front, ty: int) -> int { return f.ty.a.d[ty_head(f.ty, f.ty.b.d[ty_head(f.ty, ty)])] }
fn lane_size(e: int) -> int { return fmt_size(num_fmt(e)) }
fn lane_signed(e: int) -> bool { let k = num_fmt(e) ; return k == M_I8() || k == M_I16() || k == M_I32() || k == M_I64() && e != TY_U64() }
fn regs_of(bytes: int) -> int { return (bytes + 15) / 16 }

fn vec_op(mut g: Low, op: int, sh: int, a: int, b: int, c: int, x: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let p = real(g, a)
    let q = if b == 0 - 1 { 0 - 1 } else { real(g, b) }
    let r = if c == 0 - 1 { 0 - 1 } else { real(g, c) }
    return emit(g.m, op, T_V(), p, q, r, x, sh)
}
fn vec_both(mut g: Low, op: int, a: int, b: int) -> int { return vec_op(g, op, 0, a, b, 0 - 1, 0) }
fn vec_words(mut g: Low, low: int, high: int) -> int {
    let v = vec_op(g, O_VSPLAT(), 3, num(g, low), 0 - 1, 0 - 1, 0)
    if low == high { return v }
    return vec_op(g, O_VINS(), 3, v, num(g, high), 0 - 1, 1)
}
fn vec_zero(mut g: Low) -> int { return vec_words(g, 0, 0) }

// ---- one lane ----------------------------------------------------------------------------------------------------------------------------
// Number i of register v as a value of type e
fn lane_take(mut g: Low, e: int, v: int, i: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let sh = ctz64(lane_size(e))
    if e == TY_BOOL() { return iop(g, O_AND(), T_I32(), emit(g.m, O_VEXT(), T_I32(), real(g, v), 0 - 1, 0 - 1, i, 0), kst(g, T_I32(), 1)) }
    let x = emit(g.m, O_VEXT(), num_rty(e), real(g, v), 0 - 1, 0 - 1, i, sh)
    if num_fmt(e) == M_I8() { return iun(g, O_SEXT8(), T_I64(), x) }
    if num_fmt(e) == M_I16() { return iun(g, O_SEXT16(), T_I64(), x) }
    return x
}
fn lane_bits(mut g: Low, e: int, x: int) -> int { return if e == TY_BOOL() { iop(g, O_SUB(), T_I32(), kst(g, T_I32(), 0), x) } else { x } }
fn lane_put(mut g: Low, e: int, v: int, i: int, x: int) -> int {
    let y = lane_bits(g, e, x)
    return vec_op(g, O_VINS(), ctz64(lane_size(e)), v, y, 0 - 1, i)
}
fn lane_splat(mut g: Low, e: int, x: int) -> int {
    let y = lane_bits(g, e, x)
    return vec_op(g, O_VSPLAT(), ctz64(lane_size(e)), y, 0 - 1, 0 - 1, 0)
}
// The same number in all lanes
fn simd_splat(mut f: Front, mut g: Low, ty: int, x: int) -> int {
    let m = lay_parts(g, row(f, g, ty))
    let r = val_new(g, m)
    let v = lane_splat(g, lane_ty(f, ty), x)
    for i in irange(0, m) { part_set(g, r, i, v) }
    return r
}
fn simd_lane(mut f: Front, mut g: Low, ty: int, v: int, i: int) -> int {
    let e = lane_ty(f, ty)
    let l = 16 / lane_size(e)
    return lane_take(g, e, part(g, v, i / l), i % l)
}
// v[i]: the position may be known only at run time, then the lanes go through memory
fn simd_at(mut f: Front, mut g: Low, n: int, ty: int, v: int, i: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    index_check(f, g, n, i, num(g, lane_n(f, ty)))
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, i)
    if is_kst(g, x) { return simd_lane(f, g, ty, v, cval(g, x)) }
    let e = lane_ty(f, ty)
    let m = lay_parts(g, row(f, g, ty))
    let at = slot_new(g, 16 * m, 16)
    for j in irange(0, m) { put_store(g, at, 0 - 1, 16 * j, M_V(), part(g, v, j)) }
    let k = if e == TY_BOOL() { M_U8() } else { num_fmt(e) }
    let y = put_load(g, num_rty(e), at, x, 0, k + (ctz64(lane_size(e)) << 4))
    return if e == TY_BOOL() { iop(g, O_AND(), T_I32(), y, kst(g, T_I32(), 1)) } else { y }
}
// x op y for two numbers of type e; exact ones of less than 64 bits are computed as int and have to fit
fn lane_calc(mut f: Front, mut g: Low, n: int, op: int, e: int, x: int, y: int) -> int {
    if op > OP_REM() || is_float_ty(e) || lane_size(e) == 8 { return ar_bin(f, g, n, op, e, x, y) }
    return narrow(f, g, n, e, ar_bin(f, g, n, op, TY_INT(), widen(g, e, x), widen(g, e, y)), false)
}
// Every lane through the function for one number; b = one number for all lanes when `one`, a second value otherwise, no_val() = none
fn lane_each(mut f: Front, mut g: Low, n: int, op: int, ty: int, a: int, b: int, one: bool) -> int {
    let e = lane_ty(f, ty)
    let m = lay_parts(g, row(f, g, ty))
    let l = 16 / lane_size(e)
    let r = val_new(g, m)
    for j in irange(0, m) { part_set(g, r, j, vec_zero(g)) }
    for i in irange(0, lane_n(f, ty)) {
        let x = simd_lane(f, g, ty, a, i)
        let y = if b == no_val() { ar_neg(f, g, n, e, x) } else { lane_calc(f, g, n, op, e, x, if one { part(g, b, 0) } else { simd_lane(f, g, ty, b, i) }) }
        part_set(g, r, i / l, lane_put(g, e, part(g, r, i / l), i % l, y))
    }
    return r
}

// ---- masks ----------------------------------------------------------------------------------------------------------------------------------
// The wide lanes g.s.w2[w..], each `size` bytes, as bytes; they are remembered. g.s.w2 is cut back to w
fn mask_make(mut f: Front, mut g: Low, n: int, size: int, w: int) -> int {
    let m = regs_of(n)
    let r = val_new(g, m)
    let keep = g.s.ext.lanes.pool.n
    ints_push(g.s.ext.lanes.pool, size)
    let regs = g.s.w2.n - w
    for i in irange(0, regs) { ints_push(g.s.ext.lanes.pool, g.s.w2.d[w + i]) }
    mut s = size
    mut k = regs
    while s > 1 && g.dead == 0 {
        s = s / 2
        let half = (k + 1) / 2
        for j in irange(0, half) { g.s.w2.d[w + j] = vec_op(g, O_VXTN(), ctz64(s), g.s.w2.d[w + 2 * j], if 2 * j + 1 < k { g.s.w2.d[w + 2 * j + 1] } else { 0 - 1 }, 0 - 1, 0) }
        k = half
    }
    for q in irange(0, m) { part_set(g, r, q, g.s.w2.d[w + q]) }
    g.s.w2.n = w
    if size > 1 && g.dead == 0 { ints_push(g.s.ext.lanes.key, part(g, r, 0)) ; ints_push(g.s.ext.lanes.at, keep) }
    return r
}
// Mask v of n lanes with lanes of `size` bytes: pushed to g.s.w2
fn mask_wide(mut g: Low, v: int, n: int, size: int) {
    if g.dead == 1 { return }
    let regs = regs_of(n * size)
    let first = part(g, v, 0)
    if size > 1 {
        mut i = g.s.ext.lanes.key.n
        while i > 0 {
            i -= 1
            let at = g.s.ext.lanes.at.d[i]
            if g.s.ext.lanes.key.d[i] == first && g.s.ext.lanes.pool.d[at] == size {
                for j in irange(0, regs) { ints_push(g.s.w2, g.s.ext.lanes.pool.d[at + 1 + j]) }
                return
            }
        }
    }
    let w = g.s.w2.n
    for k in irange(0, regs_of(n)) { ints_push(g.s.w2, part(g, v, k)) }
    mut s = 1
    while s < size {
        let from = g.s.w2.n
        for q in irange(0, regs_of(n * s * 2)) { ints_push(g.s.w2, vec_op(g, O_VSXTL(), ctz64(s), g.s.w2.d[w + q / 2], 0 - 1, 0 - 1, q & 1)) }
        let made = g.s.w2.n - from
        for z in irange(0, made) { g.s.w2.d[w + z] = g.s.w2.d[from + z] }
        g.s.w2.n = w + made
        s = s * 2
    }
}
// Bytes of register j that belong to a lane, as a mask; -1 = all
fn mask_used(mut g: Low, n: int, j: int) -> int {
    let k = n - 16 * j
    if k >= 16 { return 0 - 1 }
    if k == 8 { return vec_words(g, 0 - 1, 0) }
    return vec_words(g, if k > 8 { 0 - 1 } else { (1 << (8 * k)) - 1 }, if k > 8 { (1 << (8 * (k - 8))) - 1 } else { 0 })
}
// Is any lane true, are all
fn mask_any(mut g: Low, v: int, n: int, all: bool) -> int {
    if g.dead == 1 { return 0 - 1 }
    let first = part(g, v, 0)
    mut i = g.s.ext.lanes.key.n
    while i > 0 {
        i -= 1
        let at = g.s.ext.lanes.at.d[i]
        if g.s.ext.lanes.key.d[i] == first {
            let size = g.s.ext.lanes.pool.d[at]
            if size > 1 {
                let bytes = n * size
                let regs = regs_of(bytes)
                // Every second one first, then both halves: neighbours become one register of 256 bits on x86-64
                mut x = 0 - 1
                mut odd = 0 - 1
                for j in irange(0, regs) {
                    mut y = g.s.ext.lanes.pool.d[at + 1 + j]
                    let used = mask_used(g, bytes, j)
                    if used >= 0 { y = if all { vec_both(g, O_VOR(), y, vec_op(g, O_VNOT(), 0, used, 0 - 1, 0 - 1, 0)) } else { vec_both(g, O_VAND(), y, used) } }
                    if (j & 1) == 0 { x = if x == 0 - 1 { y } else { vec_both(g, if all { O_VAND() } else { O_VOR() }, x, y) } }
                    else { odd = if odd == 0 - 1 { y } else { vec_both(g, if all { O_VAND() } else { O_VOR() }, odd, y) } }
                }
                if odd != 0 - 1 { x = vec_both(g, if all { O_VAND() } else { O_VOR() }, x, odd) }
                if g.dead == 1 { return 0 - 1 }
                let z = emit(g.m, if all { O_VUMINV() } else { O_VUMAXV() }, T_I32(), real(g, x), 0 - 1, 0 - 1, 0, if all { 0 } else { 2 })
                return icmp(g, C_NE(), T_I32(), z, kst(g, T_I32(), 0))
            }
        }
    }
    let regs = regs_of(n)
    mut x = 0 - 1
    for j in irange(0, regs) {
        mut y = part(g, v, j)
        let used = mask_used(g, n, j)
        if used >= 0 { y = if all { vec_both(g, O_VOR(), y, vec_op(g, O_VNOT(), 0, used, 0 - 1, 0 - 1, 0)) } else { vec_both(g, O_VAND(), y, used) } }
        x = if x == 0 - 1 { y } else { vec_both(g, if all { O_VAND() } else { O_VOR() }, x, y) }
    }
    if g.dead == 1 { return 0 - 1 }
    let z = emit(g.m, if all { O_VUMINV() } else { O_VUMAXV() }, T_I32(), real(g, x), 0 - 1, 0 - 1, 0, 0)
    return icmp(g, C_NE(), T_I32(), z, kst(g, T_I32(), 0))
}
// Bit i = lane i, at most 64 lanes
fn mask_word(mut g: Low, v: int, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    mut all = num(g, 0)
    let weight = vec_words(g, 0 - 9205322385119247871, 0 - 9205322385119247871)
    for j in irange(0, min2(regs_of(n), 4)) {
        mut x = vec_both(g, O_VAND(), part(g, v, j), weight)
        for k in irange(0, 3) { x = vec_op(g, O_VADDP(), 0, x, x, 0 - 1, 0) }
        if g.dead == 1 { return 0 - 1 }
        mut y = emit(g.m, O_VEXT(), T_I64(), real(g, x), 0 - 1, 0 - 1, 0, 1)
        if n - 16 * j < 16 { y = iop(g, O_AND(), T_I64(), y, num(g, (1 << (n - 16 * j)) - 1)) }
        all = iop(g, O_OR(), T_I64(), all, iop(g, O_SHL(), T_I64(), y, num(g, 16 * j)))
    }
    return all
}
// 4 bits per lane (0x0 or 0xF) via shrn.8b for n <= 16
fn mask_nibbles(mut g: Low, v: int, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    if n <= 16 {
        let y = vec_op(g, O_VSHRN(), 0, part(g, v, 0), 0 - 1, 0 - 1, 4)
        if g.dead == 1 { return 0 - 1 }
        mut w = emit(g.m, O_VEXT(), T_I64(), real(g, y), 0 - 1, 0 - 1, 0, 3)
        if n < 16 { w = iop(g, O_AND(), T_I64(), w, num(g, (1 << (4 * n)) - 1)) }
        return w
    }
    return mask_word(g, v, n)
}
// Number of true lanes: sum wide mask registers (each lane is 0 or -1) directly with O_VADD + O_VADDV, then negate
fn mask_count(mut g: Low, v: int, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let first = part(g, v, 0)
    mut i = g.s.ext.lanes.key.n
    while i > 0 {
        i -= 1
        let at = g.s.ext.lanes.at.d[i]
        if g.s.ext.lanes.key.d[i] == first {
            let size = g.s.ext.lanes.pool.d[at]
            if size > 1 && n <= 64 {
                let bytes = n * size
                let regs = regs_of(bytes)
                let sh = ctz64(size)
                mut x = 0 - 1
                for j in irange(0, regs) {
                    mut y = g.s.ext.lanes.pool.d[at + 1 + j]
                    let used = mask_used(g, bytes, j)
                    if used >= 0 { y = vec_both(g, O_VAND(), y, used) }
                    x = if x == 0 - 1 { y } else { vec_op(g, O_VADD(), sh, x, y, 0 - 1, 0) }
                }
                if g.dead == 1 { return 0 - 1 }
                if sh == 3 {
                    let z = emit(g.m, O_VADDV(), T_I64(), real(g, x), 0 - 1, 0 - 1, 0, 3)
                    return iop(g, O_SUB(), T_I64(), num(g, 0), z)
                }
                let z = emit(g.m, O_VADDV(), T_I32(), real(g, x), 0 - 1, 0 - 1, 0, sh)
                mut pos = iop(g, O_SUB(), T_I32(), kst(g, T_I32(), 0), z)
                if sh == 1 { pos = iop(g, O_AND(), T_I32(), pos, kst(g, T_I32(), 65535)) }
                return put_conv(g, O_ZEXT(), T_I64(), pos, 0)
            }
        }
    }
    if n < 256 {
        let regs = regs_of(n)
        mut x = 0 - 1
        for j in irange(0, regs) {
            mut y = part(g, v, j)
            let used = mask_used(g, n, j)
            if used >= 0 { y = vec_both(g, O_VAND(), y, used) }
            x = if x == 0 - 1 { y } else { vec_op(g, O_VADD(), 0, x, y, 0 - 1, 0) }
        }
        if g.dead == 1 { return 0 - 1 }
        let z = emit(g.m, O_VADDV(), T_I32(), real(g, x), 0 - 1, 0 - 1, 0, 0)
        let pos = iop(g, O_AND(), T_I32(), iop(g, O_SUB(), T_I32(), kst(g, T_I32(), 0), z), kst(g, T_I32(), 255))
        return put_conv(g, O_ZEXT(), T_I64(), pos, 0)
    }
    return iun(g, O_POPCNT(), T_I64(), mask_word(g, v, n))
}
fn mask_choose(mut f: Front, mut g: Low, m: int, a: int, b: int, ty: int) -> int {
    let regs = lay_parts(g, row(f, g, ty))
    let r = val_new(g, regs)
    let w = g.s.w2.n
    mask_wide(g, m, lane_n(f, ty), lane_size(lane_ty(f, ty)))
    if g.dead == 0 { for j in irange(0, regs) { part_set(g, r, j, vec_op(g, O_VBSL(), 0, g.s.w2.d[w + j], part(g, a, j), part(g, b, j), 0)) } }
    g.s.w2.n = w
    return r
}

// ---- operators ------------------------------------------------------------------------------------------------------------------------------
fn simd_compare(mut f: Front, mut g: Low, op: int, ty: int, a: int, b: int) -> int {
    let e = lane_ty(f, ty)
    let sh = ctz64(lane_size(e))
    let real_ = is_float_ty(e)
    // a < b is b > a
    let turn = op == OP_LT() || op == OP_LE()
    let o = if op == OP_EQ() || op == OP_NE() { if real_ { O_VFCMEQ() } else { O_VCMEQ() } }
            else if op == OP_GT() || op == OP_LT() { if real_ { O_VFCMGT() } else if lane_signed(e) { O_VCMGT() } else { O_VCMHI() } }
            else { if real_ { O_VFCMGE() } else if lane_signed(e) { O_VCMGE() } else { O_VCMHS() } }
    let w = g.s.w2.n
    for j in irange(0, lay_parts(g, row(f, g, ty))) {
        let x = part(g, if turn { b } else { a }, j)
        mut y = vec_op(g, o, sh, x, part(g, if turn { a } else { b }, j), 0 - 1, 0)
        if op == OP_NE() { y = vec_op(g, O_VNOT(), 0, y, 0 - 1, 0 - 1, 0) }
        ints_push(g.s.w2, y)
    }
    return mask_make(f, g, lane_n(f, ty), lane_size(e), w)
}

fn lane_float_op(op: int) -> int { return if op == OP_ADD() { O_VFADD() } else if op == OP_SUB() { O_VFSUB() } else if op == OP_MUL() { O_VFMUL() } else if op == OP_DIV() { O_VFDIV() } else { 0 } }
fn lane_whole_op(op: int, signed: bool) -> int {
    if op == OP_ADD() || op == OP_WADD() { return O_VADD() }
    if op == OP_SUB() || op == OP_WSUB() { return O_VSUB() }
    if op == OP_MUL() || op == OP_WMUL() { return O_VMUL() }
    if op == OP_SADD() { return if signed { O_VSQADD() } else { O_VUQADD() } }
    if op == OP_SSUB() { return if signed { O_VSQSUB() } else { O_VUQSUB() } }
    if op == OP_AND() { return O_VAND() }
    if op == OP_OR() { return O_VOR() }
    if op == OP_XOR() { return O_VXOR() }
    return 0
}
// Did lane by lane r = a op b leave the range of the type? A register that is not 0 where it did
fn lane_left(mut g: Low, op: int, e: int, a: int, b: int, r: int) -> int {
    let sh = ctz64(lane_size(e))
    if op == OP_MUL() {
        // The product twice as wide has to be the same number as the narrow one
        let wide = if lane_signed(e) { O_VSMULL() } else { O_VUMULL() }
        let back = if lane_signed(e) { O_VSXTL() } else { O_VUXTL() }
        let low = vec_op(g, O_VXOR(), 0, vec_op(g, wide, sh, a, b, 0 - 1, 0), vec_op(g, back, sh, r, 0 - 1, 0 - 1, 0), 0 - 1, 0)
        let high = vec_op(g, O_VXOR(), 0, vec_op(g, wide, sh, a, b, 0 - 1, 1), vec_op(g, back, sh, r, 0 - 1, 0 - 1, 1), 0 - 1, 0)
        return vec_both(g, O_VOR(), low, high)
    }
    if !lane_signed(e) { return if op == OP_ADD() { vec_op(g, O_VCMHI(), sh, a, r, 0 - 1, 0) } else { vec_op(g, O_VCMHI(), sh, b, a, 0 - 1, 0) } }
    let x = vec_both(g, O_VXOR(), a, r)
    let y = vec_both(g, O_VXOR(), if op == OP_ADD() { b } else { a }, if op == OP_ADD() { r } else { b })
    return vec_op(g, O_VSAR(), sh, vec_both(g, O_VAND(), x, y), 0 - 1, 0 - 1, 8 * lane_size(e) - 1)
}
// Register j of n lanes of `size` bytes: bytes that belong to no lane are cleared
fn lane_only(mut g: Low, v: int, bytes: int, j: int) -> int {
    let used = mask_used(g, bytes, j)
    return if used < 0 { v } else { vec_both(g, O_VAND(), v, used) }
}

fn simd_bin(mut f: Front, mut g: Low, n: int, op: int, ty: int, a: int, b: int) -> int {
    let e = lane_ty(f, ty)
    let sh = ctz64(lane_size(e))
    let regs = lay_parts(g, row(f, g, ty))
    let exact = op == OP_ADD() || op == OP_SUB() || op == OP_MUL()
    let o = if is_float_ty(e) { lane_float_op(op) } else { lane_whole_op(op, lane_signed(e)) }
    // f16 has no lanes yet, products of 64 bits and divisions of whole numbers have no instruction
    if o == 0 || (is_float_ty(e) && lane_size(e) < 4) || (o == O_VMUL() && sh == 3) { return lane_each(f, g, n, op, ty, a, b, false) }
    let r = val_new(g, regs)
    mut left = 0 - 1
    for j in irange(0, regs) {
        let x = vec_op(g, o, sh, part(g, a, j), part(g, b, j), 0 - 1, 0)
        part_set(g, r, j, x)
        if exact && !is_float_ty(e) && g.dead == 0 {
            let bad = lane_only(g, lane_left(g, op, e, part(g, a, j), part(g, b, j), x), lane_n(f, ty) * lane_size(e), j)
            left = if left == 0 - 1 { bad } else { vec_both(g, O_VOR(), left, bad) }
        }
    }
    if left != 0 - 1 && g.dead == 0 {
        let z = emit(g.m, O_VUMAXV(), T_I32(), real(g, left), 0 - 1, 0 - 1, 0, 2)
        must(g, icmp(g, C_EQ(), T_I32(), z, kst(g, T_I32(), 0)), site_at(f, g, if op == OP_ADD() { K_ADD() } else if op == OP_SUB() { K_SUB() } else { K_MUL() }, n))
    }
    return r
}
// v << k, v >> k: one count for all lanes
fn simd_shift(mut f: Front, mut g: Low, n: int, op: int, ty: int, a: int, by: int) -> int {
    let e = lane_ty(f, ty)
    if g.dead == 1 { return none_of(f, g, ty) }
    let k = real(g, by)
    if is_kst(g, k) && op == OP_SHR() || is_kst(g, k) && op == OP_SHL() {
        if cval(g, k) >= 0 && cval(g, k) < 8 * lane_size(e) {
            let regs = lay_parts(g, row(f, g, ty))
            let r = val_new(g, regs)
            for j in irange(0, regs) { part_set(g, r, j, vec_op(g, if op == OP_SHL() { O_VSHL() } else if lane_signed(e) { O_VSAR() } else { O_VSHR() }, ctz64(lane_size(e)), part(g, a, j), 0 - 1, 0 - 1, cval(g, k))) }
            return r
        }
    }
    return lane_each(f, g, n, op, ty, a, val1(g, k), true)
}

// The value x of type tx as one of type ty: a single number goes to all lanes
fn simd_side(mut f: Front, mut g: Low, x: int, tx: int, ty: int, n: int) -> int {
    if is_lanes(f, tx) || g.dead == 1 { return x }
    let e = lane_ty(f, ty)
    return simd_splat(f, g, ty, if tx == e { part(g, x, 0) } else { num_conv(f, g, n, tx, e, part(g, x, 0)) })
}
// One of both operands has lanes
fn simd_op(mut f: Front, mut g: Low, n: int, op: int, x: int, tx: int, y: int, ty: int) -> int {
    let t = if is_lanes(f, tx) { tx } else { ty }
    g.m.pos = n
    if op == OP_SHL() || op == OP_SHR() { if !is_lanes(f, ty) { return simd_shift(f, g, n, op, t, x, widen(g, ty, part(g, y, 0))) } }
    let a = simd_side(f, g, x, tx, t, n)
    let b = simd_side(f, g, y, ty, t, n)
    if g.dead == 1 { return none_of(f, g, ty_of(f, g, n)) }
    if op >= OP_EQ() && op <= OP_GE() { return simd_compare(f, g, op, t, a, b) }
    return simd_bin(f, g, n, op, t, a, b)
}
// -v, !v
fn simd_un(mut f: Front, mut g: Low, n: int, op: int, ty: int, a: int) -> int {
    let e = lane_ty(f, ty)
    let regs = lay_parts(g, row(f, g, ty))
    if op == OP_NEG() && !is_float_ty(e) { return lane_each(f, g, n, op, ty, a, no_val(), false) }
    let r = val_new(g, regs)
    for j in irange(0, regs) { part_set(g, r, j, vec_op(g, if op == OP_NEG() { O_VFNEG() } else { O_VNOT() }, if op == OP_NEG() { ctz64(lane_size(e)) } else { 0 }, part(g, a, j), 0 - 1, 0 - 1, 0)) }
    return r
}
// a * b + c, c - a * b and a * b - c with one rounding, like single numbers
fn simd_fused(mut f: Front, mut g: Low, op: int, first: bool, ty: int, a: int, b: int, c: int) -> int {
    let sh = ctz64(lane_size(lane_ty(f, ty)))
    let regs = lay_parts(g, row(f, g, ty))
    let r = val_new(g, regs)
    for j in irange(0, regs) {
        mut z = part(g, c, j)
        if op == OP_SUB() && first { z = vec_op(g, O_VFNEG(), sh, z, 0 - 1, 0 - 1, 0) }
        part_set(g, r, j, vec_op(g, if op == OP_SUB() && !first { O_VFNMA() } else { O_VFMA() }, sh, part(g, a, j), part(g, b, j), z, 0))
    }
    return r
}

// A product written here and something that is added to it or taken from it
fn simd_sum_of(mut f: Front, mut g: Low, n: int, op: int, a: int, b: int) -> int {
    let ty = ty_of(f, g, n)
    let first = is_product(f, g, a)
    let m = if first { a } else { b }
    let e1 = f.ast.b.d[m]
    let e2 = f.ast.c.d[m]
    let before = if first { 0 } else { simd_side(f, g, ex(f, g, a), ty_after(f, g, a), ty, n) }
    let x = simd_side(f, g, ex(f, g, e1), ty_after(f, g, e1), ty, n)
    let y = simd_side(f, g, ex(f, g, e2), ty_after(f, g, e2), ty, n)
    let c = if first { simd_side(f, g, ex(f, g, b), ty_after(f, g, b), ty, n) } else { before }
    if g.dead == 1 { return none_of(f, g, ty) }
    g.m.pos = n
    return simd_fused(f, g, op, first, ty, x, y, c)
}

// ---- lanes joined into one number --------------------------------------------------------------------------------------------------------------
// l[j] op l[j + w] for w = n / 2 .. 1; what: 0 = sum, 1 = smallest, 2 = largest
fn simd_join(mut f: Front, mut g: Low, n: int, ty: int, v: int, what: int) -> int {
    let e = lane_ty(f, ty)
    if what != 0 && !is_float_ty(e) && lane_size(e) < 8 && lane_n(f, ty) * lane_size(e) % 16 == 0 {
        // The registers first, then across the lanes of one: the order does not matter for the least and the greatest integer
        let regs = lay_parts(g, row(f, g, ty))
        let least = what == 1
        let both = if lane_signed(e) { if least { O_VSMIN() } else { O_VSMAX() } } else if least { O_VUMIN() } else { O_VUMAX() }
        let over = if lane_signed(e) { if least { O_VSMINV() } else { O_VSMAXV() } } else if least { O_VUMINV() } else { O_VUMAXV() }
        mut all = part(g, v, 0)
        for q in irange(1, regs) { all = vec_op(g, both, ctz64(lane_size(e)), all, part(g, v, q), 0 - 1, 0) }
        if g.dead == 1 { return 0 - 1 }
        // Lanes of up to 16 bits are numbers of 64 bits, with zeros or the sign, as every lane that is taken out
        let one = emit(g.m, over, T_I32(), real(g, all), 0 - 1, 0 - 1, 0, ctz64(lane_size(e)))
        if num_rty(e) == T_I32() { return one }
        return emit(g.m, if lane_signed(e) { O_SEXT() } else { O_ZEXT() }, T_I64(), one, 0 - 1, 0 - 1, 0, 0)
    }
    let count = lane_n(f, ty)
    let w = g.s.w2.n
    for i in irange(0, count) { ints_push(g.s.w2, simd_lane(f, g, ty, v, i)) }
    mut k = count
    while k > 1 {
        let half = k / 2
        // With an odd number the last one waits
        for j in irange(0, half) { g.s.w2.d[w + j] = lane_join(f, g, n, e, what, g.s.w2.d[w + j], g.s.w2.d[w + k - half + j]) }
        k = k - half
    }
    let r = g.s.w2.d[w]
    g.s.w2.n = w
    return r
}
fn lane_join(mut f: Front, mut g: Low, n: int, e: int, what: int, a: int, b: int) -> int {
    if what == 0 { return lane_calc(f, g, n, OP_ADD(), e, a, b) }
    if is_float_ty(e) { return put2(g, if what == 1 { O_FMIN() } else { O_FMAX() }, num_rty(e), a, b) }
    return choose(g, ar_cmp(g, if what == 1 { OP_LT() } else { OP_GT() }, e, a, b), a, b)
}
// The exact sum of whole numbers below 64 bits: neighbours are added into lanes twice as wide until two of 64 bits are left
// rty: the type of the total. An `int` holds it always (6.1), a narrow type that somebody has asked for is tested
fn simd_total(mut f: Front, mut g: Low, n: int, ty: int, v: int, rty: int) -> int {
    let e = lane_ty(f, ty)
    if lane_n(f, ty) * lane_size(e) % 16 != 0 {
        mut one = num(g, 0)
        for i in irange(0, lane_n(f, ty)) { one = iop(g, O_ADD(), T_I64(), one, widen(g, e, simd_lane(f, g, ty, v, i))) }
        return if lane_size(rty) < 8 { lane_fits(f, g, n, e, real(g, one)) } else { one }
    }
    let o = if lane_signed(e) { O_VSADALP() } else { O_VUADALP() }
    mut all = vec_zero(g)
    for j in irange(0, lay_parts(g, row(f, g, ty))) {
        mut x = part(g, v, j)
        for k in irange(ctz64(lane_size(e)), 2) { x = vec_op(g, o, k, vec_zero(g), x, 0 - 1, 0) }
        all = vec_op(g, o, 2, all, x, 0 - 1, 0)
    }
    if g.dead == 1 { return 0 - 1 }
    let sum = emit(g.m, O_VADDV(), T_I64(), real(g, all), 0 - 1, 0 - 1, 0, 3)
    return if lane_size(rty) < 8 { lane_fits(f, g, n, e, sum) } else { sum }
}
// The i64 value x has to be one of type e
fn lane_fits(mut f: Front, mut g: Low, n: int, e: int, x: int) -> int {
    let size = 8 * lane_size(e)
    let low = if lane_signed(e) { 0 - (1 << (size - 1)) } else { 0 }
    must(g, icmp(g, C_ULT(), T_I64(), iop(g, O_SUB(), T_I64(), x, num(g, low)), num(g, 1 << size)), site_at(f, g, K_ADD(), n))
    return if num_rty(e) == T_I32() { put_conv(g, O_TRUNC(), T_I32(), x, 0) } else { x }
}

// ---- lanes in a new order --------------------------------------------------------------------------------------------------------------------------
// Tables of 1 to 4 registers, all of a and then all of b, looked up with constant bytes
// The order is written as a list, or `given` is a run in the data of the program that was computed while compiling
fn simd_shuffle(mut f: Front, mut g: Low, n: int, ty: int, a: int, b: int, given: int) -> int {
    let order = arg_expr(f, list_at(f.ast, f.ast.b.d[n], 1))
    let e = lane_ty(f, ty)
    let size = lane_size(e)
    let count = lane_n(f, ty)
    let regs = lay_parts(g, row(f, g, ty))
    let r = val_new(g, regs)
    let list = if f.ast.k.d[order] == N_ARRAY() { f.ast.a.d[order] } else { 0 }
    if list != 0 && list_len(f.ast, list) != count { ice(f, g, "a shuffle with another number of lanes", n) ; return none_of(f, g, ty) }
    let w = g.s.w2.n
    for i in irange(0, count) {
        let x = real(g, part(g, if list != 0 { ex(f, g, list_at(f.ast, list, i)) } else { place_get(f, g, run_place(f, g, given, TY_INT(), num(g, i)), n) }, 0))
        if g.dead == 1 { g.s.w2.n = w ; return none_of(f, g, ty) }
        if !is_kst(g, x) { ice(f, g, "a shuffle with an order that is not constant", n) ; g.s.w2.n = w ; return none_of(f, g, ty) }
        index_check(f, g, n, x, num(g, 2 * count))
        if g.dead == 1 { g.s.w2.n = w ; return none_of(f, g, ty) }
        ints_push(g.s.w2, cval(g, x))
    }
    // Every register of the result on its own: which of the registers of a and b does it take bytes from?
    for h in irange(0, regs) {
        let t = g.w.n
        for k in irange(0, 16) {
            let q = (16 * h + k) / size
            if q >= count { continue }
            let from = shuffle_byte(g, w, q, size, k) / 16
            if !in_words(g, t, from) { ints_push(g.w, from) }
        }
        let used = g.w.n - t
        // The byte that the first one stands at, when the others follow it one by one
        let first = shuffle_byte(g, w, 16 * h / size, size, 0)
        mut run = 16 * h + 16 <= count * size && first + 16 <= 32 * regs
        for k2 in irange(0, 16) { if run { run = shuffle_byte(g, w, (16 * h + k2) / size, size, k2) == first + k2 } }
        if run {
            let x0 = part(g, if first / 16 < regs { a } else { b }, first / 16 % regs)
            if first % 16 == 0 { part_set(g, r, h, x0) } else {
                let next = first / 16 + 1
                part_set(g, r, h, vec_op(g, O_VEXTQ(), 0, x0, part(g, if next < regs { a } else { b }, next % regs), 0 - 1, first % 16))
            }
        } else if used <= 4 && 16 * h + 16 <= count * size {
            mut low = 0
            mut high = 0
            for k in irange(0, 16) {
                let byte = shuffle_byte(g, w, (16 * h + k) / size, size, k)
                mut at = 0
                while g.w.d[t + at] != byte / 16 { at += 1 }
                let here = at * 16 + byte % 16
                if k < 8 { low = bor(low, here << (8 * k)) } else { high = bor(high, here << (8 * (k - 8))) }
            }
            for u in irange(0, used) { let of = g.w.d[t + u] ; g.w.d[t + u] = part(g, if of < regs { a } else { b }, of % regs) }
            part_set(g, r, h, lane_table(g, t, used, vec_words(g, low, high)))
        } else {
            part_set(g, r, h, vec_zero(g))
            for q in irange(16 * h / size, min2(count, (16 * h + 16) / size)) {
                let from = g.s.w2.d[w + q]
                let y = simd_lane(f, g, ty, if from < count { a } else { b }, from % count)
                part_set(g, r, h, lane_put(g, e, part(g, r, h), q % (16 / size), y))
            }
        }
        g.w.n = t
    }
    g.s.w2.n = w
    return r
}
// Byte k of register-sized pieces of lane q of the result, counted through the registers of a and then of b
fn shuffle_byte(g: Low, w: int, q: int, size: int, k: int) -> int { return g.s.w2.d[w + q] * size + k % size }
fn in_words(g: Low, t: int, x: int) -> bool {
    for i in irange(t, g.w.n) { if g.w.d[i] == x { return true } }
    return false
}
// The bytes `index` picks from the registers g.w[t..], 1 to 4 of them; 0 for an index outside. Each table gets the index less what stands before it: the
// positions of the others are 16 or more then, also those that went below 0
fn lane_table(mut g: Low, t: int, regs: int, index: int) -> int {
    mut r = vec_op(g, O_VTBL(), 0, g.w.d[t], index, 0 - 1, 0)
    for i in irange(1, regs) {
        let less = vec_op(g, O_VSUB(), 0, index, vec_words(g, 16 * i * 72340172838076673, 16 * i * 72340172838076673), 0 - 1, 0)
        r = vec_both(g, O_VOR(), r, vec_op(g, O_VTBL(), 0, g.w.d[t + i], less, 0 - 1, 0))
    }
    return r
}
fn simd_table(mut f: Front, mut g: Low, n: int, ty: int, v: int, index: int, rty: int) -> int {
    let bytes = lane_n(f, ty) * lane_size(lane_ty(f, ty))
    let regs = lay_parts(g, row(f, g, ty))
    if lane_size(lane_ty(f, ty)) != 1 || bytes % 16 != 0 || regs > 4 { ice(f, g, "a table of 16, 32, 48 or 64 bytes is needed", n) ; return none_of(f, g, rty) }
    // As many lanes as the index has
    let made = lay_parts(g, row(f, g, rty))
    let r = val_new(g, made)
    let t = g.w.n
    for i in irange(0, regs) { ints_push(g.w, part(g, v, i)) }
    for j in irange(0, made) { part_set(g, r, j, lane_table(g, t, regs, part(g, index, j))) }
    g.w.n = t
    return r
}

// ---- memory ---------------------------------------------------------------------------------------------------------------------------------------------
// n lanes that do not fill the last register: exactly their bytes are touched
fn simd_partly(mut f: Front, ty: int) -> bool { return is_lanes(f, ty) && lane_n(f, ty) * lane_size(lane_ty(f, ty)) % 16 != 0 }
fn simd_read(mut f: Front, mut g: Low, ty: int, at: int) -> int {
    let bytes = lane_n(f, ty) * lane_size(lane_ty(f, ty))
    let regs = lay_parts(g, row(f, g, ty))
    let r = val_new(g, regs)
    for j in irange(0, bytes / 16) { part_set(g, r, j, put_load(g, T_V(), at, 0 - 1, 16 * j, M_V())) }
    mut v = vec_zero(g)
    mut o = 0
    mut size = 8
    while size > 0 {
        if (bytes % 16 & size) != 0 {
            let k = if size == 8 { M_I64() } else if size == 4 { M_U32() } else if size == 2 { M_U16() } else { M_U8() }
            let x = put_load(g, if size == 4 { T_I32() } else { T_I64() }, at, 0 - 1, bytes - bytes % 16 + o, k)
            v = vec_op(g, O_VINS(), ctz64(size), v, x, 0 - 1, o / size)
            o += size
        }
        size = size / 2
    }
    part_set(g, r, regs - 1, v)
    return r
}
fn simd_write(mut f: Front, mut g: Low, ty: int, at: int, v: int) {
    let bytes = lane_n(f, ty) * lane_size(lane_ty(f, ty))
    for j in irange(0, bytes / 16) { put_store(g, at, 0 - 1, 16 * j, M_V(), part(g, v, j)) }
    let last = part(g, v, regs_of(bytes) - 1)
    mut o = 0
    mut size = 8
    while size > 0 && g.dead == 0 {
        if (bytes % 16 & size) != 0 {
            let k = if size == 8 { M_I64() } else if size == 4 { M_U32() } else if size == 2 { M_U16() } else { M_U8() }
            let x = emit(g.m, O_VEXT(), if size == 4 { T_I32() } else { T_I64() }, real(g, last), 0 - 1, 0 - 1, o / size, ctz64(size))
            put_store(g, at, 0 - 1, bytes - bytes % 16 + o, k, x)
            o += size
        }
        size = size / 2
    }
}

// ---- the built-in functions ----------------------------------------------------------------------------------------------------------------------------------
fn is_simd_prim(b: int) -> bool { return (b >= B_V_SPLAT() && b <= B_V_SAME()) || (b >= B_V_NIBBLES() && b <= B_V_STORE4()) }
// A function of numbers for lanes: fma(v, a, b), sqrt
fn simd_named(b: int) -> int {
    if b == B_FMA() { return B_V_FMA() }
    if b == B_SQRT() { return B_V_SQRT() }
    if b == B_FABS() { return B_V_ABS() }
    if b == B_FMIN() { return B_V_MIN() }
    if b == B_FMAX() { return B_V_MAX() }
    return b
}

fn simd_loadn(mut f: Front, mut g: Low, n: int, c: int, k: int, rty: int) -> int {
    let p = cl_get(g, c, 0)
    let pty = cl_ty(g, c, 0)
    let e = ty_head(f.ty, f.ty.a.d[pty])
    let size = lane_size(e)
    let q = ptr_place(f, g, p, pty, num(g, 0))
    mem_use_place(g, q, n)
    if g.dead == 1 { return none_of(f, g, rty) }
    let x = emit(g.m, O_LOADN(), T_V(), real(g, place_addr(g, q)), 0 - 1, 0 - 1, k, ctz64(size))
    let r = val_new(g, k)
    part_set(g, r, 0, x)
    for j in irange(1, k) {
        part_set(g, r, j, emit(g.m, O_PROJ(), T_V(), x, 0 - 1, 0 - 1, j, 0))
    }
    return r
}

fn simd_storen(mut f: Front, mut g: Low, n: int, c: int, k: int) -> int {
    let p = cl_get(g, c, 0)
    let pty = cl_ty(g, c, 0)
    let e = ty_head(f.ty, f.ty.a.d[pty])
    let size = lane_size(e)
    let q = ptr_place(f, g, p, pty, num(g, 0))
    mem_write(g, q, 0, n)
    if g.dead == 1 { return no_val() }
    let addr = real(g, place_addr(g, q))
    let at = g.m.pool.n
    ints_push(g.m.pool, addr)
    for j in irange(0, k) { ints_push(g.m.pool, real(g, part(g, cl_get(g, c, j + 1), 0))) }
    emit(g.m, O_STOREN(), T_NONE(), at, k + 1, 0 - 1, 0, ctz64(size))
    return no_val()
}

fn prim_simd(mut f: Front, mut g: Low, n: int, b: int, c: int, rty: int) -> int {
    if b >= B_V_LOAD2() && b <= B_V_LOAD4() { return simd_loadn(f, g, n, c, b - B_V_LOAD2() + 2, rty) }
    if b >= B_V_STORE2() && b <= B_V_STORE4() { return simd_storen(f, g, n, c, b - B_V_STORE2() + 2) }
    let v = cl_get(g, c, 0)
    let ty = cl_ty(g, c, 0)
    if b == B_V_SPLAT() { return simd_splat(f, g, rty, part(g, v, 0)) }
    let count = lane_n(f, ty)
    if b == B_V_LANE() { return val1(g, simd_at(f, g, n, ty, v, cl_int(g, c, 1))) }
    if b == B_V_SUM() && !is_float_ty(lane_ty(f, ty)) && lane_size(lane_ty(f, ty)) < 8 { return val1(g, simd_total(f, g, n, ty, v, rty)) }
    if b == B_V_SUM() { return val1(g, simd_join(f, g, n, ty, v, 0)) }
    if b == B_V_LEAST() || b == B_V_MOST() { return val1(g, simd_join(f, g, n, ty, v, b - B_V_LEAST() + 1)) }
    if b == B_V_ANY() || b == B_V_ALL() { return val1(g, mask_any(g, v, count, b == B_V_ALL())) }
    if b == B_V_BITS() { return val1(g, mask_word(g, v, count)) }
    if b == B_V_NIBBLES() { return val1(g, mask_nibbles(g, v, count)) }
    if b == B_V_COUNT() { return val1(g, mask_count(g, v, count)) }
    if b == B_V_SELECT() { return mask_choose(f, g, v, cl_get(g, c, 1), cl_get(g, c, 2), rty) }
    if b == B_V_TABLE() { return simd_table(f, g, n, ty, v, cl_get(g, c, 1), rty) }
    if b == B_V_SHUFFLE() { return simd_shuffle(f, g, n, ty, v, cl_get(g, c, 1), cl_get(g, c, 2)) }
    if b == B_V_WITH() {
        let i = real(g, cl_int(g, c, 1))
        index_check(f, g, n, i, num(g, count))
        if g.dead == 0 && is_kst(g, i) {
            let e = lane_ty(f, ty)
            let l = 16 / lane_size(e)
            let r = val_part(g, v, 0, lay_parts(g, row(f, g, ty)))
            part_set(g, r, cval(g, i) / l, lane_put(g, e, part(g, v, cval(g, i) / l), cval(g, i) % l, cl_num(g, c, 2)))
            return r
        }
    }
    return simd_more(f, g, n, b, c, rty)
}

// Functions of numbers, lane by lane
fn simd_more(mut f: Front, mut g: Low, n: int, b: int, c: int, rty: int) -> int {
    let v = cl_get(g, c, 0)
    let ty = cl_ty(g, c, 0)
    let e = lane_ty(f, ty)
    let sh = ctz64(lane_size(e))
    let real_ = is_float_ty(e)
    let regs = lay_parts(g, row(f, g, ty))
    mut o = 0
    if b == B_V_SQRT() && real_ { o = O_VFSQRT() }
    if b == B_V_ABS() { if real_ { o = O_VFABS() } else { return simd_abs(f, g, n, ty, v) } }
    if b == B_FLOOR() { o = O_VFFLOOR() }
    if b == B_CEIL() { o = O_VFCEIL() }
    if b == B_TRUNC() { o = O_VFTRUNC() }
    if b == B_ROUND_EVEN() { o = O_VFROUND() }
    if b == B_V_MIN() || b == B_V_MAX() {
        if real_ { o = if b == B_V_MIN() { O_VFMIN() } else { O_VFMAX() } }
        else if sh < 3 { o = if b == B_V_MIN() { if lane_signed(e) { O_VSMIN() } else { O_VUMIN() } } else { if lane_signed(e) { O_VSMAX() } else { O_VUMAX() } } }
        else { return mask_choose(f, g, simd_compare(f, g, if b == B_V_MIN() { OP_LT() } else { OP_GT() }, ty, v, cl_get(g, c, 1)), v, cl_get(g, c, 1), ty) }
    }
    if b == B_V_FMA() && real_ { return simd_fused(f, g, OP_ADD(), true, ty, v, cl_get(g, c, 1), cl_get(g, c, 2)) }
    if b == B_V_SAME() {
        if lane_n(f, ty) * lane_size(e) != lane_n(f, rty) * lane_size(lane_ty(f, rty)) { ice(f, g, "from_bits with lanes that have another size together", n) ; return none_of(f, g, rty) }
        return val_part(g, v, 0, regs)
    }
    if o == 0 { ice(f, g, "an operation on lanes that is not finished", n) ; return none_of(f, g, rty) }
    let r = val_new(g, regs)
    for j in irange(0, regs) { part_set(g, r, j, vec_op(g, o, sh, part(g, v, j), if b == B_V_MIN() || b == B_V_MAX() { part(g, cl_get(g, c, 1), j) } else { 0 - 1 }, 0 - 1, 0)) }
    return r
}

// The smallest number has no counterpart: the task ends
fn simd_abs(mut f: Front, mut g: Low, n: int, ty: int, v: int) -> int {
    let e = lane_ty(f, ty)
    if !lane_signed(e) { return v }
    let sh = ctz64(lane_size(e))
    let r = val_new(g, lay_parts(g, row(f, g, ty)))
    mut left = 0 - 1
    for j in irange(0, lay_parts(g, row(f, g, ty))) {
        let x = vec_op(g, O_VABS(), sh, part(g, v, j), 0 - 1, 0 - 1, 0)
        part_set(g, r, j, x)
        let bad = lane_only(g, vec_op(g, O_VSAR(), sh, x, 0 - 1, 0 - 1, 8 * lane_size(e) - 1), lane_n(f, ty) * lane_size(e), j)
        left = if left == 0 - 1 { bad } else { vec_both(g, O_VOR(), left, bad) }
    }
    if g.dead == 1 { return r }
    let z = emit(g.m, O_VUMAXV(), T_I32(), real(g, left), 0 - 1, 0 - 1, 0, 2)
    must(g, icmp(g, C_EQ(), T_I32(), z, kst(g, T_I32(), 0)), site_at(f, g, K_NEG(), n))
    return r
}

// simd<T, n>(x), simd<T, n>(a, b, ..)
fn simd_new(mut f: Front, mut g: Low, n: int, ty: int) -> int {
    let list = f.ast.b.d[n]
    let e = lane_ty(f, ty)
    let count = list_len(f.ast, list)
    if count == 1 { return simd_splat(f, g, ty, part(g, ex(f, g, arg_expr(f, list_at(f.ast, list, 0))), 0)) }
    let r = val_new(g, lay_parts(g, row(f, g, ty)))
    let l = 16 / lane_size(e)
    for j in irange(0, lay_parts(g, row(f, g, ty))) { part_set(g, r, j, vec_zero(g)) }
    for i in irange(0, count) {
        let x = part(g, ex(f, g, arg_expr(f, list_at(f.ast, list, i))), 0)
        part_set(g, r, i / l, lane_put(g, e, part(g, r, i / l), i % l, x))
    }
    return r
}
