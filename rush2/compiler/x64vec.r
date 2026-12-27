// Vector operations in x86-64 instructions, 128 bits wide. Many have no instruction of their own and become several.
//
// Such a sequence is written down in its natural order as rows in c.near and then emitted from its end, because the
// selection goes backwards. A row: word, result, operand n, operand r/m, third operand, number.

fn XVROW() -> int { return 6 }
fn XVLIT() -> int { return 0 - 1000 }   // an operand r/m below: literal XVLIT() - row, from memory

fn xvg_row(mut c: X64, d: int, w: int, n: int, x: int, a: int, y: int) -> int {
    ints_push(c.near, w)
    ints_push(c.near, d)
    ints_push(c.near, n)
    ints_push(c.near, x)
    ints_push(c.near, a)
    ints_push(c.near, y)
    return d
}
// A new vector: w(n, x) with the number y behind it if w wants one
fn xv(mut c: X64, w: int, n: int, x: int, y: int) -> int { return xvg_row(c, xnew_v(c), w, n, x, NONE(), y) }
fn xv2(mut c: X64, opc: int, n: int, x: int) -> int { return xv(c, xw_int(opc), n, x, 0) }
fn xv1(mut c: X64, opc: int, x: int) -> int { return xv(c, xw_int1(opc), NONE(), x, 0) }
// The bits of x where mask a is negative, those of n elsewhere
fn xvblend(mut c: X64, w: int, n: int, x: int, a: int) -> int { return xvg_row(c, xnew_v(c), w, n, x, a, 0) }
// Shifts of lanes: how = 6 left, 2 right, 4 right with the sign
fn xvshift(mut c: X64, shape: int, how: int, x: int, k: int) -> int { return if k == 0 { x } else { xv(c, xw_shift(0x170 + shape, how), NONE(), x, k) } }

// Emits the rows, the last one with result d
fn xv_done(mut c: X64, d: int, last: int) {
    let n = c.near.n
    if n == 0 {
        xem_copy(c, d, last)
        return
    }
    if c.near.d[n - XVROW() + 1] == last { c.near.d[n - XVROW() + 1] = d } else { xem_copy(c, d, last) }
    mut i = n - XVROW()
    while i >= 0 {
        xv_emit(c, i)
        i -= XVROW()
    }
    c.near.n = 0
}

fn xv_emit(mut c: X64, i: int) {
    let w = c.near.d[i]
    let d = c.near.d[i + 1]
    let n = c.near.d[i + 2]
    let x = c.near.d[i + 3]
    let a = c.near.d[i + 4]
    mut f = XR_D()
    if n >= 0 { f += XR_N() }
    if a >= 0 { f += XR_A() }
    if ((w >> 21) & 3) != 0 { f += XR_IMM() }
    mut e = 0
    if x == NONE() { e = xem(c, w, f + XR_RMD(), d, n, NONE(), a) }
    else if x <= XVLIT() {
        xa_other(c, AS_LIT(), XVLIT() - x, 0)
        e = xem_mem(c, w, f, d, n, a)
    } else {
        mut whole = 0
        // Shifts by a number exist between registers only
        if x >= VIRT() && (w & 0x8000) == 0 { whole = b2i(c.t.kind.d[x - VIRT()] == 2) * XR_MOK() }
        e = xem(c, w, f + XR_M() + whole, d, n, x, a)
    }
    c.s.y[e] = c.near.d[i + 5]
}

// A literal as operand r/m: from memory where it is used once
fn xvl(mut c: X64, lo: int, hi: int) -> int {
    if c.sel.home != c.sel.cur || (lo == 0 && hi == 0) { return xl_literal(c, lo, hi) }
    return XVLIT() - xlit(c, lo, hi, 16)
}
// The low bits of x in every lane
fn xv_same(shape: int, x: int) -> int {
    if shape == 0 { return (x & 255) * 0x0101010101010101 }
    if shape == 1 { return (x & 65535) * 0x0001000100010001 }
    if shape == 2 { return zext32(x) * 0x0000000100000001 }
    return x
}
fn xvs(mut c: X64, shape: int, x: int) -> int { return xvl(c, xv_same(shape, x), xv_same(shape, x)) }
fn xvs_reg(mut c: X64, shape: int, x: int) -> int { return xl_literal(c, xv_same(shape, x), xv_same(shape, x)) }
fn xv_not(mut c: X64, x: int) -> int { return xv2(c, XI_XOR(), x, xvs(c, 3, 0 - 1)) }
fn xv_sign(shape: int) -> int { return 1 << ((8 << shape) - 1) }

// ---- tables ----------------------------------------------------------------------------------------
fn xv_add(shape: int) -> int { return 0x8001FC + shape - (if shape == 3 { 43 } else { 0 }) }        // fc fd fe d4
fn xv_sub(shape: int) -> int { return 0x1F8 + shape }
fn xv_eq(shape: int) -> int { return if shape == 3 { 0x229 } else { 0x800174 + shape } }
fn xv_gt(shape: int) -> int { return if shape == 3 { 0x237 } else { 0x164 + shape } }
// op: 0 smin, 1 smax, 2 umin, 3 umax
fn xv_mm(op: int, shape: int) -> int {
    if op == 0 { return if shape == 0 { 0x238 } else if shape == 1 { 0x1EA } else { 0x239 } }
    if op == 1 { return if shape == 0 { 0x23C } else if shape == 1 { 0x1EE } else { 0x23D } }
    if op == 2 { return if shape == 0 { 0x1DA } else if shape == 1 { 0x23A } else { 0x23B } }
    return if shape == 0 { 0x1DE } else if shape == 1 { 0x23E } else { 0x23F }
}
fn xv_zip(high: int, shape: int) -> int { return if shape == 3 { 0x16C + high } else { 0x160 + shape + 8 * high } }

// ---- pieces ------------------------------------------------------------------------------------------
// Unsigned a > b with 64 bits
fn xv_above(mut c: X64, a: int, b: int) -> int {
    let s = xvs(c, 3, 1 << 63)
    let x = xv2(c, XI_XOR(), a, s)
    let y = xv2(c, XI_XOR(), b, s)
    return xv2(c, 0x237, x, y)
}

// The lower halves of the lanes of a, then those of b or zeros; shape is the one of the result
fn xv_trunc(mut c: X64, shape: int, a: int, b: int) -> int {
    if b >= 0 && shape == 2 { return xv(c, XW_SHUFPS(), a, b, 0x88) }
    let lo = if shape == 0 { 0x0E0C0A0806040200 } else if shape == 1 { 0x0D0C090805040100 } else { 0x0B0A090803020100 }
    let t = xvl(c, lo, 0 - 0x7F7F7F7F7F7F7F80)     // 0x80 in every byte
    let x = xv2(c, XI_SHUFB(), a, t)
    if b < 0 { return x }
    let y = xv2(c, XI_SHUFB(), b, t)
    return xv2(c, 0x16C, x, y)
}

// Saturation has changed something where the result differs from the plain one: the sticky flag notes it
fn xv_stick(mut c: X64, got: int, plain: int) {
    let x = xv2(c, XI_XOR(), got, plain)
    xvg_row(c, c.sel.qc, xw_int(XI_OR()), c.sel.qc, x, NONE(), 0)
}

// Smallest or largest float of every lane: a number wins over none, -0 is less than +0
fn xv_fminmax(mut c: X64, ty: int, most: bool, a: int, b: int) -> int {
    let w = xw_fvec(if most { XF_MAX() } else { XF_MIN() }, ty)
    let x = xv(c, w, a, b, 0)
    let y = xv(c, w, b, a, 0)
    let both = xv(c, xw_fvec(if most { XF_AND() } else { XF_OR() }, 0), x, y, 0)
    let na = xv(c, xw_cmpfv(ty), a, a, 3)
    let nb = xv(c, xw_cmpfv(ty), b, b, 3)
    let t = xvblend(c, xw_blendf(ty), both, b, na)
    return xvblend(c, xw_blendf(ty), t, a, nb)
}

// ---- integers ----------------------------------------------------------------------------------------------
fn xv_shifted(mut c: X64, op: int, shape: int, a: int, k: int) -> int {
    let how = if op == O_VSHL() { 6 } else if op == O_VSHR() { 2 } else { 4 }
    if k == 0 { return a }
    if op == O_VSAR() && k == (8 << shape) - 1 && (shape == 0 || shape == 3) { return xv2(c, xv_gt(shape), xl_literal(c, 0, 0), a) }
    if op == O_VSAR() && (shape == 0 || shape == 3) {
        // The sign goes to its new place, and the subtraction spreads it
        let t = xv_shifted(c, O_VSHR(), shape, a, k)
        let s = xvs(c, shape, xv_sign(shape) >> k & (if shape == 0 { 255 } else { (1 << (63 - k)) }))
        let x = xv2(c, XI_XOR(), t, s)
        return xv2(c, xv_sub(shape), x, s)
    }
    if shape > 0 { return xvshift(c, shape, how, a, k) }
    let t = xvshift(c, 1, how, a, k)
    return xv2(c, XI_AND(), t, xvs(c, 0, if op == O_VSHL() { 255 << k } else { 255 >> k }))
}

fn xv_mul(mut c: X64, shape: int, a: int, b: int) -> int {
    if shape == 1 { return xv2(c, XI_MULW(), a, b) }
    if shape == 2 { return xv2(c, XI_MULD(), a, b) }
    // Products of the even bytes, and of the odd ones in the place where they belong
    let even = xv2(c, XI_MULW(), a, b)
    let low = xv2(c, XI_AND(), even, xvs(c, 1, 255))
    let x = xvshift(c, 1, 2, a, 8)
    let y = xv2(c, XI_AND(), b, xvs(c, 1, 0xFF00))
    let odd = xv2(c, XI_MULW(), x, y)
    return xv2(c, XI_OR(), low, odd)
}

// Lanes of 64 bits: the product of the lower halves, and 2^32 times the two products of a lower and an upper half.
// v is the second factor; the halves of a constant are constants
fn xv_mul_wide(mut c: X64, m: Ir, a: int, b: int, v: int) -> int {
    let r = sl_root(m, v)
    mut low = b
    mut high = 0
    if m.ins.op[r] == O_VSPLAT() && is_const(m, m.ins.a[r]) && m.ins.k[r] == 3 {
        let x = const_of(m, m.ins.a[r])
        low = xvs_reg(c, 3, x)
        high = xvs_reg(c, 3, (x >> 32) & 0xFFFFFFFF)
    } else {
        high = xvshift(c, 3, 2, b, 32)
    }
    let cross = xv2(c, xv_add(3), xv2(c, XI_MULUDQ(), a, high), xv2(c, XI_MULUDQ(), xvshift(c, 3, 2, a, 32), low))
    return xv2(c, xv_add(3), xv2(c, XI_MULUDQ(), a, low), xvshift(c, 3, 6, cross, 32))
}

fn xv_compare(mut c: X64, op: int, shape: int, a: int, b: int) -> int {
    if op == O_VCMEQ() { return xv2(c, xv_eq(shape), a, b) }
    if op == O_VCMGT() { return xv2(c, xv_gt(shape), a, b) }
    let uns = op == O_VCMHI() || op == O_VCMHS()
    if shape == 3 {
        if op == O_VCMHI() { return xv_above(c, a, b) }
        return xv_not(c, if uns { xv_above(c, b, a) } else { xv2(c, 0x237, b, a) })
    }
    if op != O_VCMHI() {
        let t = xv2(c, xv_mm(if uns { 3 } else { 1 }, shape), a, b)
        return xv2(c, xv_eq(shape), t, a)
    }
    let t = xv2(c, xv_mm(3, shape), b, a)
    return xv_not(c, xv2(c, xv_eq(shape), t, b))
}

// Sum, difference with saturation; four and eight byte lanes have no instruction
fn xv_saturated(mut c: X64, op: int, shape: int, a: int, b: int) -> int {
    let sub = op == O_VSQSUB() || op == O_VUQSUB()
    let uns = op == O_VUQADD() || op == O_VUQSUB()
    if shape < 2 {
        let w = if op == O_VSQADD() { 0x1EC } else if op == O_VSQSUB() { 0x1E8 } else if op == O_VUQADD() { 0x1DC } else { 0x1D8 }
        return xv2(c, w + shape, a, b)
    }
    if uns && shape == 2 {
        if sub {
            let t = xv2(c, xv_mm(3, 2), a, b)
            return xv2(c, xv_sub(2), t, b)
        }
        let room = xv_not(c, a)
        let t = xv2(c, xv_mm(2, 2), room, b)
        return xv2(c, xv_add(2), t, a)
    }
    let r = xv2(c, if sub { xv_sub(shape) } else { xv_add(shape) }, a, b)
    if uns {
        if sub {
            let m = xv_above(c, b, a)
            return xv2(c, XI_ANDN(), m, r)
        }
        let m = xv_above(c, a, r)
        return xv2(c, XI_OR(), m, r)
    }
    // Too large when the sign of the result differs from the one both operands ask for
    let x = xv2(c, XI_XOR(), a, r)
    let y = xv2(c, XI_XOR(), if sub { a } else { r }, b)
    let o = xv2(c, XI_AND(), x, y)
    let s = if shape == 2 { xvshift(c, 2, 4, a, 31) } else { xv2(c, 0x237, xl_literal(c, 0, 0), a) }
    let most = xv2(c, XI_XOR(), s, xvs(c, shape, xv_sign(shape) - 1))
    return xvblend(c, xw_blendf(shape - 2), r, most, o)
}

// Lanes cut to half their width with saturation
fn xv_narrowed(mut c: X64, op: int, shape: int, a0: int, b0: int) -> int {
    mut a = a0
    mut b = b0
    if shape == 2 {
        a = xv_clamped(c, op, a)
        if b >= 0 { b = xv_clamped(c, op, b) }
        return xv_trunc(c, 2, a, b)
    }
    if op == O_VUQXTN() {
        let most = xvs(c, shape + 1, if shape == 0 { 255 } else { 65535 })
        a = xv2(c, xv_mm(2, shape + 1), a, most)
        if b >= 0 { b = xv2(c, xv_mm(2, shape + 1), b, most) }
    }
    let w = if op == O_VSQXTN() { if shape == 0 { XI_PACKSSWB() } else { XI_PACKSSDW() } } else if shape == 0 { XI_PACKUSWB() } else { XI_PACKUSDW() }
    return xv2(c, w, a, if b >= 0 { b } else { xl_literal(c, 0, 0) })
}
fn xv_clamped(mut c: X64, op: int, x: int) -> int {
    if op == O_VUQXTN() {
        let h = xvshift(c, 3, 2, x, 32)
        let fits = xv2(c, xv_eq(3), h, xl_literal(c, 0, 0))
        return xv2(c, XI_OR(), x, xv_not(c, fits))
    }
    let most = xvs_reg(c, 3, if op == O_VSQXTN() { 0x7FFFFFFF } else { 0xFFFFFFFF })
    let least = xvs_reg(c, 3, if op == O_VSQXTN() { 0 - 0x80000000 } else { 0 })
    let m = xv2(c, 0x237, x, most)
    let t = xvblend(c, xw_blendf(1), x, most, m)
    let l = xv2(c, 0x237, least, t)
    return xvblend(c, xw_blendf(1), t, least, l)
}

// a + the sums of neighbours in b, twice as wide
fn xv_pairs(mut c: X64, uns: bool, shape: int, acc: int, x: int) -> int {
    if shape == 0 {
        let s = if uns { xv2(c, XI_MADDUBS(), x, xvs(c, 0, 1)) } else { xv2(c, XI_MADDUBS(), xvs_reg(c, 0, 1), x) }
        return xv_plus(c, 1, acc, s)
    }
    if shape == 1 && !uns { return xv_plus(c, 2, acc, xv2(c, XI_MADDWD(), x, xvs(c, 1, 1))) }
    mut odd = xvshift(c, shape + 1, 2, x, 8 << shape)
    mut even = x
    if uns { even = xv2(c, XI_AND(), x, xvs(c, shape + 1, (1 << (8 << shape)) - 1)) } else {
        // The product with 1 reads the lower half of a lane with its sign
        even = xv2(c, 0x228, x, xvs(c, 3, 1))
        odd = xv2(c, 0x228, odd, xvs(c, 3, 1))
    }
    return xv2(c, xv_add(shape + 1), xv_plus(c, shape + 1, acc, even), odd)
}

fn xv_product(mut c: X64, uns: bool, shape: int, a: int, b: int, high: int) -> int {
    if shape == 0 {
        let w = if uns { 0x230 } else { 0x220 }
        let x = if high == 1 { xv(c, XW_PSHUFD(), NONE(), a, 0xEE) } else { a }
        let y = if high == 1 { xv(c, XW_PSHUFD(), NONE(), b, 0xEE) } else { b }
        return xv2(c, XI_MULW(), xv1(c, w, x), xv1(c, w, y))
    }
    if shape == 1 {
        let lo = xv2(c, XI_MULW(), a, b)
        let hi = xv2(c, if uns { 0x8001E4 } else { 0x8001E5 }, a, b)
        return xv2(c, xv_zip(high, 1), lo, hi)
    }
    let how = if high == 1 { 0xFA } else { 0x50 }
    let x = xv(c, XW_PSHUFD(), NONE(), a, how)
    let y = xv(c, XW_PSHUFD(), NONE(), b, how)
    return xv2(c, if uns { XI_MULUDQ() } else { 0x228 }, x, y)
}

// The number in all bytes of v if it is a constant, otherwise 1 << 40
fn xl_same_byte(m: Ir, v: int) -> int {
    let r = sl_root(m, v)
    if m.ins.op[r] != O_VSPLAT() { return 1 << 40 }
    let a = m.ins.a[r]
    if m.ins.ty[a] > T_I64() || !is_const(m, a) { return 1 << 40 }
    let x = xv_same(m.ins.k[r] & 3, const_of(m, a))
    return if x == xv_same(0, x) { x & 255 } else { 1 << 40 }
}

fn xl_is_zero(m: Ir, v: int) -> bool { return xl_same_byte(m, v) == 0 }
// a + b, where a = NONE() stands for zeros
fn xv_plus(mut c: X64, shape: int, a: int, b: int) -> int { return if a == NONE() { b } else { xv2(c, xv_add(shape), a, b) } }

// Eight bytes each added up into a lane of 64 bits: the sums of pairs of what vudot with 1 has made out of four. The
// vector of bytes if v is that, otherwise -1
fn xl_byte_sums(c: X64, m: Ir, v: int) -> int {
    let r = xl_look(c, m, v)
    if r < 0 { return 0 - 1 }
    if m.ins.op[r] != O_VUDOT() || !xl_is_zero(m, m.ins.c[r]) { return 0 - 1 }
    if xl_same_byte(m, m.ins.b[r]) == 1 { return m.ins.a[r] }
    return if xl_same_byte(m, m.ins.a[r]) == 1 { m.ins.b[r] } else { 0 - 1 }
}

// c + sums of four products with the same number k: small enough, the products of two bytes fit into 16 bits
fn xv_dot_number(mut c: X64, uns: bool, a: int, k: int, acc: int) -> int {
    let size = if k < 0 { 0 - k } else { k }
    let two = if uns { xv2(c, XI_MADDUBS(), a, xvs(c, 0, size)) } else { xv2(c, XI_MADDUBS(), xvs_reg(c, 0, size), a) }
    let four = xv2(c, XI_MADDWD(), two, xvs(c, 1, 1))
    if k < 0 { return xv2(c, xv_sub(2), if acc == NONE() { xl_literal(c, 0, 0) } else { acc }, four) }
    return xv_plus(c, 2, acc, four)
}

// c + sums of four products of bytes
fn xv_dot(mut c: X64, uns: bool, a: int, b: int, acc: int) -> int {
    let oa = xvshift(c, 1, if uns { 2 } else { 4 }, a, 8)
    let ob = xvshift(c, 1, if uns { 2 } else { 4 }, b, 8)
    mut ea = 0
    mut eb = 0
    if uns {
        ea = xv2(c, XI_AND(), a, xvs(c, 1, 255))
        eb = xv2(c, XI_AND(), b, xvs(c, 1, 255))
    } else {
        ea = xvshift(c, 1, 4, xvshift(c, 1, 6, a, 8), 8)
        eb = xvshift(c, 1, 4, xvshift(c, 1, 6, b, 8), 8)
    }
    let odd = xv2(c, XI_MADDWD(), oa, ob)
    let even = xv2(c, XI_MADDWD(), ea, eb)
    return xv2(c, xv_add(2), xv_plus(c, 2, acc, odd), even)
}

fn xv_unzip(mut c: X64, second: bool, shape: int, a: int, b: int) -> int {
    if shape == 3 { return xv2(c, 0x16C + b2i(second), a, b) }
    if shape == 2 { return xv(c, XW_SHUFPS(), a, b, if second { 0xDD } else { 0x88 }) }
    mut x = a
    mut y = b
    if second {
        x = xvshift(c, shape + 1, 2, a, 8 << shape)
        y = xvshift(c, shape + 1, 2, b, 8 << shape)
    } else {
        let mask = xvs(c, shape + 1, (1 << (8 << shape)) - 1)
        x = xv2(c, XI_AND(), a, mask)
        y = xv2(c, XI_AND(), b, mask)
    }
    return xv2(c, if shape == 0 { XI_PACKUSWB() } else { XI_PACKUSDW() }, x, y)
}

fn xv_reversed(mut c: X64, shape: int, a: int, width: int) -> int {
    let turn = ((width >> 3 >> shape) - 1) << shape
    mut lo = 0
    mut hi = 0
    mut i = 7
    while i >= 0 {
        lo = (lo << 8) + (i ^ turn)
        hi = (hi << 8) + ((i + 8) ^ turn)
        i -= 1
    }
    return xv2(c, XI_SHUFB(), a, xvl(c, lo, hi))
}

fn xv_counted(mut c: X64, a: int) -> int {
    let nibbles = xvs(c, 0, 15)
    let table = xl_literal(c, 0x0302020102010100, 0x0403030203020201)
    let lo = xv2(c, XI_AND(), a, nibbles)
    let hi = xv2(c, XI_AND(), xvshift(c, 1, 2, a, 4), nibbles)
    return xv2(c, xv_add(0), xv2(c, XI_SHUFB(), table, lo), xv2(c, XI_SHUFB(), table, hi))
}

// ---- across the lanes into a general register ------------------------------------------------------------------
// Emits the rows and the way to register d: at most `bits` bits, then x ^ flip, then the extension
fn xv_out(mut c: X64, d: int, v: int, bits: int, sign: int, flip: int) {
    let wide = b2i(bits == 64)
    let last = bits < 32
    let g = if last { xnew(c) } else { d }
    if last { xem(c, (if bits == 8 { if sign == 1 { XW_SX8() } else { XW_ZX8() } } else if sign == 1 { XW_SX16() } else { XW_ZX16() }) + XP_D(), XR_DM() + XR_MOK(), d, NONE(), g, NONE()) }
    let h = if flip != 0 { xnew(c) } else { g }
    if flip != 0 { xem_twoi(c, xw_alu_imm(XA_XOR(), 0, flip), g, h, flip) }
    let r = xnew_v(c)
    xem(c, xw_movdr(wide), XR_DN() + XR_RMD(), h, r, NONE(), NONE())
    xv_done(c, r, v)
}

fn xl_across(mut c: X64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let shape = m.ins.k[v] & 3
    let a = xl_reg(c, m, m.ins.a[v])
    if op == O_VADDV() {
        if shape == 0 {
            let s = xv2(c, XI_SADBW(), a, xl_literal(c, 0, 0))
            xv_out(c, d, xv2(c, xv_add(2), s, xv(c, XW_PSHUFD(), NONE(), s, 0xEE)), 8, 0, 0)
            return
        }
        mut t = if shape == 1 { xv2(c, XI_MADDWD(), a, xvs(c, 1, 1)) } else { a }
        let k = if shape == 3 { 3 } else { 2 }
        t = xv2(c, xv_add(k), t, xv(c, XW_PSHUFD(), NONE(), t, 0xEE))
        if k == 2 { t = xv2(c, xv_add(2), t, xv(c, XW_PSHUFD(), NONE(), t, 0x55)) }
        xv_out(c, d, t, if shape == 1 { 16 } else if shape == 2 { 32 } else { 64 }, 0, 0)
        return
    }
    let how = if op == O_VSMINV() { 0 } else if op == O_VSMAXV() { 1 } else if op == O_VUMINV() { 2 } else { 3 }
    if shape == 2 {
        let w = xv_mm(how, 2)
        let t = xv2(c, w, a, xv(c, XW_PSHUFD(), NONE(), a, 0xEE))
        xv_out(c, d, xv2(c, w, t, xv(c, XW_PSHUFD(), NONE(), t, 0x55)), 32, 0, 0)
        return
    }
    // One instruction finds the smallest unsigned number of 16 bits; the others are turned into such a question
    let sign = if shape == 0 { 128 } else { 32768 }
    let flip = if how == 0 { sign } else if how == 1 { sign - 1 } else if how == 2 { 0 } else { 2 * sign - 1 }
    mut t = if flip != 0 { xv2(c, XI_XOR(), a, xvs(c, shape, flip)) } else { a }
    if shape == 0 { t = xv2(c, xv_mm(2, 0), t, xvshift(c, 1, 2, t, 8)) }
    xv_out(c, d, xv1(c, 0x241, t), 8 << shape, b2i(how < 2), flip)
}

// ---- floats -------------------------------------------------------------------------------------------------------
fn xl_across_float(mut c: X64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let ty = (m.ins.k[v] & 3) - 2
    let a = xl_reg(c, m, m.ins.a[v])
    let half = xw_int(0x16D)
    if op == O_VFADDV() {
        if ty == 1 { xv_done(c, d, xv(c, xw_fop(XF_ADD(), 1), a, xv(c, half, a, a, 0), 0)) } else {
            let t = xv(c, xw_fvec(XF_ADD(), 0), a, xv(c, XW_MOVSHDUP(), NONE(), a, 0), 0)
            xv_done(c, d, xv(c, xw_fop(XF_ADD(), 0), t, xv(c, half, t, t, 0), 0))
        }
        return
    }
    let most = op == O_VFMAXV()
    mut t = xv_fminmax(c, ty, most, a, if ty == 1 { xv(c, half, a, a, 0) } else { xv(c, XW_MOVSHDUP(), NONE(), a, 0) })
    if ty == 0 { t = xv_fminmax(c, 0, most, t, xv(c, half, t, t, 0)) }
    xv_done(c, d, t)
}

fn xv_from_int(mut c: X64, shape: int, uns: bool, a: int) -> int {
    if shape == 2 && !uns { return xv(c, XW_CVTDQ2PS(), NONE(), a, 0) }
    // Both halves are put into the fraction of a float whose exponent fits, then the exponents are taken away again;
    // only the last addition rounds
    if shape == 2 {
        let lo = xv(c, XW_BLENDW(), a, xvs(c, 2, 0x4B000000), 0xAA)
        let hi = xv(c, XW_BLENDW(), xvshift(c, 2, 2, a, 16), xvs(c, 2, 0x53000000), 0xAA)
        return xv(c, xw_fvec(XF_ADD(), 0), xv(c, xw_fvec(XF_SUB(), 0), hi, xvs(c, 2, 0x53000080), 0), lo, 0)
    }
    let lo = xv(c, XW_BLENDW(), a, xvs(c, 3, 0x4330000000000000), 0xCC)
    let hi = xv2(c, XI_XOR(), xvshift(c, 3, 2, a, 32), xvs(c, 3, if uns { 0x4530000000000000 } else { 0x4530000080000000 }))
    return xv(c, xw_fvec(XF_ADD(), 1), xv(c, xw_fvec(XF_SUB(), 1), hi, xvs(c, 3, if uns { 0x4530000000100000 } else { 0x4530000080100000 }), 0), lo, 0)
}

fn xl_to_int(mut c: X64, d: int, shape: int, uns: bool, a: int) {
    if shape == 3 {
        // One lane after the other
        let g = xnew(c)
        let h = xnew(c)
        let t = xnew_v(c)
        let u = xnew_v(c)
        let e = xem(c, xw_pinsrd(1), XR_DNM() + XR_IMM(), d, t, h, NONE())
        c.s.y[e] = 1
        xem(c, xw_movd(1), XR_DM(), t, NONE(), g, NONE())
        let q = (if uns { XZ_UI64() } else { XZ_SI() + 16 }) + 8
        xem_cold(c, q, XR_DM() + (if uns { XR_AW() } else { 0 }), h, NONE(), u, if uns { xnew_f(c) } else { NONE() })
        xem(c, xw_int(0x16D), XR_DNM(), u, a, a, NONE())
        xem_cold(c, q, XR_DM() + (if uns { XR_AW() } else { 0 }), g, NONE(), a, if uns { xnew_f(c) } else { NONE() })
        return
    }
    if !uns {
        let x = xv(c, xw_fvec(XF_AND(), 0), a, xv(c, xw_cmpfv(0), a, a, 7), 0)
        let r = xv(c, XW_CVTTPS2DQ(), NONE(), x, 0)
        xv_done(c, d, xv2(c, XI_XOR(), r, xv(c, xw_cmpfv(0), x, xvs(c, 2, 0x4F000000), 13)))
        return
    }
    let x = xv(c, xw_fvec(XF_MAX(), 0), a, xl_literal(c, 0, 0), 0)
    let lo = xv(c, XW_CVTTPS2DQ(), NONE(), x, 0)
    let hi = xv(c, XW_CVTTPS2DQ(), NONE(), xv(c, xw_fvec(XF_SUB(), 0), x, xvs(c, 2, 0x4F000000), 0), 0)
    let t = xv2(c, XI_OR(), lo, xv2(c, XI_AND(), hi, xvshift(c, 2, 4, lo, 31)))
    xv_done(c, d, xv2(c, XI_OR(), t, xv(c, xw_cmpfv(0), x, xvs(c, 2, 0x4F800000), 13)))
}

// A vector whose lanes are the same number, none of them 0 or without a value
fn xl_plain_splat(m: Ir, v: int, ty: int) -> bool {
    let r = sl_root(m, v)
    return m.ins.op[r] == O_VSPLAT() && (m.ins.k[r] & 3) == ty + 2 && xl_plain_float(m, m.ins.a[r], ty)
}

fn xl_vfloat(mut c: X64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let ty = (m.ins.k[v] & 3) - 2
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op == O_VFMA() || op == O_VFNMA() { xl_fma(c, m, d, 8 + 4 * ty, a, b, m.ins.c[v], 2 * b2i(op == O_VFNMA())) }
    else if op == O_VFADD() { xl_ftwo_swap(c, m, xw_fvec(XF_ADD(), ty), d, 16, a, b) }
    else if op == O_VFMUL() { xl_ftwo_swap(c, m, xw_fvec(XF_MUL(), ty), d, 16, a, b) }
    else if op == O_VFSUB() { xl_ftwo(c, m, xw_fvec(XF_SUB(), ty), d, 16, a, b) }
    else if op == O_VFDIV() { xl_ftwo(c, m, xw_fvec(XF_DIV(), ty), d, 16, a, b) }
    else if op == O_VFNEG() || op == O_VFABS() {
        let sign = if ty == 0 { 1 << 31 } else { 1 << 63 }
        let n = xl_reg(c, m, a)
        xv_done(c, d, xv(c, xw_fvec(if op == O_VFNEG() { XF_XOR() } else { XF_AND() }, 0), n, xvs(c, ty + 2, if op == O_VFNEG() { sign } else { ~sign }), 0))
    }
    else if op == O_VFSQRT() { xl_vone(c, m, xw_fvec1(XF_SQRT(), ty), d, a) }
    else if op == O_VFMIN() || op == O_VFMAX() {
        let w = xw_fvec(if op == O_VFMAX() { XF_MAX() } else { XF_MIN() }, ty)
        if xl_plain_splat(m, b, ty) { xl_ftwo(c, m, w, d, 16, a, b) }
        else if xl_plain_splat(m, a, ty) { xl_ftwo(c, m, w, d, 16, b, a) }
        else { xv_done(c, d, xv_fminmax(c, ty, op == O_VFMAX(), xl_reg(c, m, a), xl_reg(c, m, b))) }
    }
    else if op <= O_VFCMGE() {
        xl_ftwo(c, m, xw_cmpfv(ty), d, 16, a, b)
        c.s.f[c.s.cnt - 1] = c.s.f[c.s.cnt - 1] + XR_IMM()
        c.s.y[c.s.cnt - 1] = if op == O_VFCMEQ() { 0 } else if op == O_VFCMGT() { 14 } else { 13 }
    }
    else {
        xl_vone(c, m, xw_roundv(ty), d, a)
        c.s.f[c.s.cnt - 1] = c.s.f[c.s.cnt - 1] + XR_IMM()
        c.s.y[c.s.cnt - 1] = xround_mode(op - O_VFFLOOR())
    }
}

fn xl_vone(mut c: X64, m: Ir, w: int, d: int, a: int) {
    xl_arg(c, m, a, 16)
    xem_arg(c, w, XR_D(), d, NONE(), NONE())
}

// ---- lanes -----------------------------------------------------------------------------------------------------------
fn xl_splat(mut c: X64, m: Ir, d: int, shape: int, a: int) {
    let ty = m.ins.ty[a]
    if is_const(m, a) {
        let x = xv_same(shape, if ty >= T_F32() { m.ins.x[sl_root(m, a)] } else { const_of(m, a) })
        let e = xem(c, 0, XR_D() + xk_of(XK_FLT()), d, NONE(), NONE(), NONE())
        c.s.x[e] = if x == 0 { 0 } else { xlit(c, x, x, 16) }
        c.s.y[e] = if x == 0 { 2 } else { 3 }
        return
    }
    let w = if ty == T_F32() { XW_BROADCASTSS() } else if ty == T_F64() { XW_MOVDDUP() } else { xw_pbroadcast(shape) }
    let u = if ty >= T_F32() { xl_load_of(c, m, a, 1 << shape) } else { xl_low_load(c, m, a, 1 << shape) }
    if u >= 0 {
        xl_addr_of(c, m, u)
        xem_mem(c, w, XR_D(), d, NONE(), NONE())
        return
    }
    if ty >= T_F32() {
        xem(c, w, XR_DM(), d, NONE(), xl_reg(c, m, a), NONE())
        return
    }
    let t = xnew_v(c)
    xem(c, w, XR_DM(), d, NONE(), t, NONE())
    xem(c, xw_movd(b2i(shape == 3)), XR_DM(), t, NONE(), xl_reg(c, m, a), NONE())
}

fn xl_lane(mut c: X64, m: Ir, d: int, shape: int, ty: int, a: int, lane: int) {
    let n = xl_reg(c, m, a)
    mut e = 0
    if ty >= T_F32() {
        if lane == 0 { e = xem_copy(c, d, n) }
        else if shape == 3 || lane == 2 { e = xem(c, xw_int(0x16D), XR_DNM(), d, n, n, NONE()) }
        else if lane == 1 { e = xem(c, XW_MOVSHDUP(), XR_DM(), d, NONE(), n, NONE()) }
        else { e = xem(c, XW_SHUFPS(), XR_DNM() + XR_IMM(), d, n, n, NONE()) }
        c.s.y[e] = 0xFF
        return
    }
    if lane == 0 && shape >= 2 { e = xem(c, xw_movdr(shape - 2), XR_DN() + XR_RMD(), d, n, NONE(), NONE()) }
    else if shape == 1 { e = xem(c, XW_PEXTRWR(), XR_DM() + XR_IMM(), d, NONE(), n, NONE()) }
    else { e = xem(c, if shape == 0 { XW_PEXTRB() } else { xw_pextrd(shape - 2) }, XR_DN() + XR_RMD() + XR_IMM(), d, n, NONE(), NONE()) }
    c.s.y[e] = lane
}

fn xl_insert(mut c: X64, m: Ir, d: int, shape: int, a: int, b: int, lane: int) {
    if shape == 3 && lane == 1 && m.ins.ty[b] == T_F64() {
        // Two numbers become a vector: the first one need not be in both lanes before
        let s = xl_look(c, m, a)
        if s >= 0 {
            if m.ins.op[s] == O_VSPLAT() && m.ins.k[s] == 3 && m.ins.ty[m.ins.a[s]] == T_F64() {
                // vmovhpd takes the second one from memory
                if xl_load_of(c, m, b, 8) >= 0 {
                    xl_ftwo(c, m, xw_int(0x116), d, 8, m.ins.a[s], b)
                    return
                }
                let first = xl_reg(c, m, m.ins.a[s])
                xem(c, xw_int(0x16C), XR_DNM(), d, first, xl_reg(c, m, b), NONE())
                return
            }
        }
    }
    let n = xl_reg(c, m, a)
    let x = xl_reg(c, m, b)
    mut w = XW_PINSRB()
    mut y = lane
    if m.ins.ty[b] >= T_F32() {
        if shape == 2 {
            w = XW_INSERTPS()
            y = lane << 4
        } else if lane == 0 {
            w = XW_BLENDPD()
            y = 1
        } else {
            xem(c, xw_int(0x16C), XR_DNM(), d, n, x, NONE())
            return
        }
    } else if shape == 1 { w = XW_PINSRW() } else if shape >= 2 { w = xw_pinsrd(shape - 2) }
    let e = xem(c, w, XR_DNM() + XR_IMM(), d, n, x, NONE())
    c.s.y[e] = y
}

// Are the lanes of v all ones or all zeros?
fn xl_is_mask(m: Ir, v: int) -> bool { return xl_is_mask_of(m, v, 4) }
fn xl_is_mask_of(m: Ir, v: int, left: int) -> bool {
    let r = sl_root(m, v)
    let op = m.ins.op[r]
    if op == O_VAND() || op == O_VOR() || op == O_VXOR() { return left > 0 && xl_is_mask_of(m, m.ins.a[r], left - 1) && xl_is_mask_of(m, m.ins.b[r], left - 1) }
    if op == O_VNOT() { return left > 0 && xl_is_mask_of(m, m.ins.a[r], left - 1) }
    if op == O_VXTN() { return left > 0 && xl_is_mask_of(m, m.ins.a[r], left - 1) && (m.ins.b[r] < 0 || xl_is_mask_of(m, m.ins.b[r], left - 1)) }
    return (op >= O_VCMEQ() && op <= O_VCMHS()) || (op >= O_VFCMEQ() && op <= O_VFCMGE())
}

// ---- the sticky flag ----------------------------------------------------------------------------------------------------
fn xl_sticky(mut c: X64, m: Ir, v: int, want: int) {
    let op = m.ins.op[v]
    let q = c.sel.qc
    if op == O_QCCLR() {
        if q == 0 { return }
        let e = xem(c, 0, XR_D() + xk_of(XK_FLT()), q, NONE(), NONE(), NONE())
        c.s.y[e] = 2
        return
    }
    if op == O_CHKQC() {
        let e = xem(c, XW_PTEST(), XR_N() + XR_M() + XR_FSET() + xk_of(XK_CHK()), NONE(), q, q, NONE())
        c.s.c[e] = XC_NE()
        c.s.q[e] = xchk_new(c, m.ins.x[v])
        return
    }
    if want == 0 { return }
    let e = xem(c, 0, XR_D() + XR_FUSE() + xk_of(XK_SET()), want, NONE(), NONE(), NONE())
    c.s.c[e] = XC_NE()
    xem(c, XW_PTEST(), XR_N() + XR_M() + XR_FSET(), NONE(), q, q, NONE())
}

// ---- records of two to four lanes ------------------------------------------------------------------------------------------
// The bytes of vector j that belong into vector k, for records of n lanes: at their new places, 0x80 = zero elsewhere.
// apart: from memory to one vector for each field, otherwise the way back
fn xv_record_table(mut c: X64, shape: int, n: int, j: int, k: int, apart: bool) -> int {
    let size = 1 << shape
    mut lo = 0
    mut hi = 0
    mut i = 15
    while i >= 0 {
        let lane = i >> shape
        // Number of the lane among all of them, and where it comes from
        let at = if apart { lane * n + k } else { k * (16 >> shape) + lane }
        let from = if apart { at >> (4 - shape) } else { at % n }
        let inside = if apart { at & ((16 >> shape) - 1) } else { at / n }
        let byte = if from == j { inside * size + (i & (size - 1)) } else { 0x80 }
        if i >= 8 { hi = (hi << 8) + byte } else { lo = (lo << 8) + byte }
        i -= 1
    }
    return xvl(c, lo, hi)
}

// Records of three lanes with 4 bytes. Taken from the registers they lie in without leaving their places, the lanes of a field
// are complete and only in the wrong order: two blends and a shuffle, which is its own way back
fn xv_threes(mut c: X64, apart: bool) {
    mut from = 0
    if !apart {
        // First every field in the order its lanes have in memory
        from = 3
        for k in irange(0, 3) { ints_push(c.work, xv(c, XW_PSHUFD(), NONE(), c.work.d[k], xv_three_order(k))) }
    }
    for k in irange(0, 3) {
        mut mask1 = 0
        mut mask2 = 0
        for lane in irange(0, 4) {
            // Lane of register j holds field (4 * j + lane) % 3: which register has field k here, or which field stands here in register k
            let whose = if apart { (k - lane + 6) % 3 } else { (4 * k + lane) % 3 }
            if whose == 1 { mask1 += 1 << lane }
            if whose == 2 { mask2 += 1 << lane }
        }
        let x = xv(c, XW_BLENDPS(), c.work.d[from], c.work.d[from + 1], mask1)
        let y = xv(c, XW_BLENDPS(), x, c.work.d[from + 2], mask2)
        ints_push(c.work, if apart { xv(c, XW_PSHUFD(), NONE(), y, xv_three_order(k)) } else { y })
    }
    if !apart { for k in irange(0, 3) { c.work.d[3 + k] = c.work.d[6 + k] } }
}
fn xv_three_order(k: int) -> int { return if k == 0 { 0x6C } else if k == 1 { 0xB1 } else { 0xC6 } }

// The same for 8 bytes: a0 b0, c0 a1, b1 c1
fn xv_threes_wide(mut c: X64, apart: bool) {
    let x = c.work.d[0]
    let y = c.work.d[1]
    let z = c.work.d[2]
    if apart {
        ints_push(c.work, xv(c, XW_BLENDPD(), x, y, 2))
        ints_push(c.work, xv(c, XW_SHUFPD(), x, z, 1))
        ints_push(c.work, xv(c, XW_BLENDPD(), y, z, 2))
        return
    }
    ints_push(c.work, xv2(c, xv_zip(0, 3), x, y))
    ints_push(c.work, xv(c, XW_BLENDPD(), z, x, 2))
    ints_push(c.work, xv2(c, xv_zip(1, 3), y, z))
}

// Out of the registers `from` on in c.work, n of them, come n others behind them
fn xv_records(mut c: X64, shape: int, n: int, apart: bool) {
    let w0 = c.work.d[0]
    let w1 = c.work.d[1]
    if n == 3 && shape == 2 {
        xv_threes(c, apart)
        return
    }
    if n == 3 && shape == 3 {
        xv_threes_wide(c, apart)
        return
    }
    if n == 3 {
        mut k = 0
        while k < 3 {
            mut sum = 0
            mut j = 0
            while j < 3 {
                let x = xv2(c, XI_SHUFB(), c.work.d[j], xv_record_table(c, shape, 3, j, k, apart))
                sum = if j == 0 { x } else { xv2(c, XI_OR(), sum, x) }
                j += 1
            }
            ints_push(c.work, sum)
            k += 1
        }
        return
    }
    if n == 2 {
        ints_push(c.work, if apart { xv_unzip(c, false, shape, w0, w1) } else { xv2(c, xv_zip(0, shape), w0, w1) })
        ints_push(c.work, if apart { xv_unzip(c, true, shape, w0, w1) } else { xv2(c, xv_zip(1, shape), w0, w1) })
        return
    }
    let w2 = c.work.d[2]
    let w3 = c.work.d[3]
    if apart {
        let a = xv_unzip(c, false, shape, w0, w1)
        let b = xv_unzip(c, false, shape, w2, w3)
        let e = xv_unzip(c, true, shape, w0, w1)
        let f = xv_unzip(c, true, shape, w2, w3)
        ints_push(c.work, xv_unzip(c, false, shape, a, b))
        ints_push(c.work, xv_unzip(c, false, shape, e, f))
        ints_push(c.work, xv_unzip(c, true, shape, a, b))
        ints_push(c.work, xv_unzip(c, true, shape, e, f))
        return
    }
    let a = xv2(c, xv_zip(0, shape), w0, w2)
    let b = xv2(c, xv_zip(1, shape), w0, w2)
    let e = xv2(c, xv_zip(0, shape), w1, w3)
    let f = xv2(c, xv_zip(1, shape), w1, w3)
    ints_push(c.work, xv2(c, xv_zip(0, shape), a, e))
    ints_push(c.work, xv2(c, xv_zip(1, shape), a, e))
    ints_push(c.work, xv2(c, xv_zip(0, shape), b, f))
    ints_push(c.work, xv2(c, xv_zip(1, shape), b, f))
}

fn xv_rows(mut c: X64) {
    mut i = c.near.n - XVROW()
    while i >= 0 {
        xv_emit(c, i)
        i -= XVROW()
    }
    c.near.n = 0
}

fn xl_loadn(mut c: X64, m: Ir, v: int) {
    let n = m.ins.x[v]
    c.near.n = 0
    c.work.n = 0
    mut j = 0
    while j < n {
        ints_push(c.work, xnew_v(c))
        j += 1
    }
    xv_records(c, m.ins.k[v] & 3, n, true)
    if c.v.vr[v] != 0 { xem_copy(c, c.v.vr[v], c.work.d[n]) }
    mut e = c.v.next[v]
    while e != 0 {
        if c.v.vr[e - 1] != 0 { xem_copy(c, c.v.vr[e - 1], c.work.d[n + m.ins.x[e - 1]]) }
        e = c.v.next[e - 1]
    }
    xv_rows(c)
    j = n - 1
    while j >= 0 {
        xl_addr(c, m, m.ins.a[v], 0 - 1, 0, 16 * j)
        xem_mem(c, XW_MOVUPS(), XR_D(), c.work.d[j], NONE(), NONE())
        j -= 1
    }
}

fn xl_storen(mut c: X64, m: Ir, v: int) {
    let n = m.ins.b[v] - 1
    c.near.n = 0
    c.work.n = 0
    mut j = 0
    while j < n {
        ints_push(c.work, xl_reg(c, m, use_at(m, v, j + 1)))
        j += 1
    }
    xv_records(c, m.ins.k[v] & 3, n, false)
    j = n - 1
    while j >= 0 {
        xl_addr(c, m, use_at(m, v, 0), 0 - 1, 0, 16 * j)
        xem_mem(c, XW_MOVUPSS(), XR_N(), NONE(), c.work.d[n + j], NONE())
        j -= 1
    }
    xv_rows(c)
}

// ---- all of them -----------------------------------------------------------------------------------------------------------
fn xl_vector(mut c: X64, m: Ir, v: int, want: int) {
    let op = m.ins.op[v]
    if op == O_QCCLR() || op == O_CHKQC() || op == O_QCGET() {
        xl_sticky(c, m, v, want)
        return
    }
    if op == O_PREFETCH() {
        xl_addr(c, m, m.ins.a[v], 0 - 1, 0, 0)
        xem_mem(c, XW_PREFETCH(), 0, NONE(), NONE(), NONE())
        return
    }
    if op == O_LOADN() {
        xl_loadn(c, m, v)
        return
    }
    if op == O_STOREN() {
        xl_storen(c, m, v)
        return
    }
    let shape = m.ins.k[v] & 3
    let d = if want == 0 { xnew_v(c) } else { want }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let x = m.ins.x[v]
    c.near.n = 0
    if op == O_VSPLAT() { xl_splat(c, m, d, shape, a) }
    else if op == O_VEXT() { xl_lane(c, m, d, shape, m.ins.ty[v], a, x) }
    else if op == O_VINS() { xl_insert(c, m, d, shape, a, b, x) }
    else if op >= O_VADDV() && op <= O_VUMAXV() { xl_across(c, m, v, d) }
    else if op >= O_VFADDV() && op <= O_VFMAXV() { xl_across_float(c, m, v, d) }
    else if (op >= O_VFADD() && op <= O_VFCMGE()) || (op >= O_VFFLOOR() && op <= O_VFROUND()) { xl_vfloat(c, m, v, d) }
    else if op == O_VFTOSI() || op == O_VFTOUI() { xl_to_int(c, d, shape, op == O_VFTOUI(), xl_reg(c, m, a)) }
    else if op == O_VOR() && xl_table(c, m, v, d) { }
    else if xl_vsimple(c, m, v, d) { }
    else { xl_vmany(c, m, v, d) }
}

// Bits that may be set in some byte of vector r
fn xl_byte_bits(m: Ir, r: int, deep: int) -> int {
    let op = m.ins.op[r]
    let shape = m.ins.k[r] & 3
    if deep > 8 { return 255 }
    if op == O_VAND() { return xl_byte_bits(m, m.ins.a[r], deep + 1) & xl_byte_bits(m, m.ins.b[r], deep + 1) }
    if op == O_VOR() || op == O_VXOR() { return bor(xl_byte_bits(m, m.ins.a[r], deep + 1), xl_byte_bits(m, m.ins.b[r], deep + 1)) }
    if op == O_VSHR() && shape == 0 { return xl_byte_bits(m, m.ins.a[r], deep + 1) >> (m.ins.x[r] & 7) }
    if op == O_VSPLAT() && is_const(m, m.ins.a[r]) && m.ins.ty[m.ins.a[r]] <= T_I64() {
        let x = xv_same(shape, const_of(m, m.ins.a[r]))
        mut all = 0
        for i in irange(0, 8) { all = bor(all, (x >> (8 * i)) & 255) }
        return all
    }
    return 255
}

// Does the shuffle of the processor do the same as vtbl with index r? It takes the lower four bits, and gives 0 where the highest one is set
fn xl_picks(m: Ir, r: int) -> bool {
    if m.ins.op[r] == O_VINS() && m.ins.k[r] == 3 && m.ins.ty[m.ins.b[r]] == T_I64() && is_const(m, m.ins.b[r]) { return xl_picks_word(const_of(m, m.ins.b[r])) && xl_picks(m, m.ins.a[r]) }
    if m.ins.op[r] == O_VSPLAT() && is_const(m, m.ins.a[r]) && m.ins.ty[m.ins.a[r]] <= T_I64() { return xl_picks_word(xv_same(m.ins.k[r] & 3, const_of(m, m.ins.a[r]))) }
    return xl_byte_bits(m, r, 0) < 16
}
fn xl_picks_word(x: int) -> bool {
    for i in irange(0, 8) {
        let k = (x >> (8 * i)) & 255
        if k > 15 && k < 128 { return false }
    }
    return true
}

// Part p of a table that vector r is looked up in: vtbl(part, index - 16 p), with the index in c.near.d[4]
fn xl_table_part(mut c: X64, m: Ir, r: int) -> bool {
    if m.ins.op[r] != O_VTBL() || c.v.uses[r] != 1 || c.v.vr[r] != 0 { return false }
    mut index = m.ins.b[r]
    mut part = 0
    if m.ins.op[index] == O_VSUB() && (m.ins.k[index] & 3) == 0 {
        let by = m.ins.b[index]
        if m.ins.op[by] == O_VSPLAT() && is_const(m, m.ins.a[by]) && m.ins.ty[m.ins.a[by]] <= T_I64() {
            let x = xv_same(m.ins.k[by] & 3, const_of(m, m.ins.a[by]))
            for i in irange(1, 4) { if x == xv_same(0, 16 * i) { part = i } }
            if part > 0 { index = m.ins.a[index] }
        }
    }
    if c.near.d[4] < 0 { c.near.d[4] = index }
    if c.near.d[4] != index || c.near.d[part] >= 0 { return false }
    c.near.d[part] = m.ins.a[r]
    return true
}

// A table of 64 or 32 bytes whose index is known to be inside: each part is asked with the lower four bits of the index, the bits above
// choose one of the answers. v is the sum of the parts
fn xl_table(mut c: X64, m: Ir, v: int, d: int) -> bool {
    ints_fill(c.near, 5, 0 - 1)
    mut at = v
    mut n = 1
    mut ok = true
    while ok && n < 5 && m.ins.op[at] == O_VOR() && (at == v || (c.v.uses[at] == 1 && c.v.vr[at] == 0)) {
        let left = m.ins.op[m.ins.a[at]] == O_VTBL()
        let leaf = if left && m.ins.op[m.ins.b[at]] != O_VTBL() { m.ins.a[at] } else { m.ins.b[at] }
        ok = xl_table_part(c, m, leaf)
        at = m.ins.a[at] + m.ins.b[at] - leaf
        n += 1
    }
    if ok { ok = xl_table_part(c, m, at) }
    let index = c.near.d[4]
    if ok { ok = (n == 4 || n == 2) && c.near.d[0] >= 0 && c.near.d[1] >= 0 }
    if ok && n == 4 { ok = c.near.d[2] >= 0 && c.near.d[3] >= 0 }
    if ok { ok = xl_byte_bits(m, index, 0) < 16 * n }
    let t0 = c.near.d[0]
    let t1 = c.near.d[1]
    let t2 = c.near.d[2]
    let t3 = c.near.d[3]
    c.near.n = 0
    if !ok { return false }
    let x = xl_reg(c, m, index)
    let a = xl_reg(c, m, t0)
    let b = xl_reg(c, m, t1)
    let e = if n == 4 { xl_reg(c, m, t2) } else { NONE() }
    let f = if n == 4 { xl_reg(c, m, t3) } else { NONE() }
    // The bit that chooses goes to the top of its byte
    let one = xvshift(c, 2, 6, x, 3)
    let low = xvblend(c, XW_BLENDB(), xv2(c, XI_SHUFB(), a, x), xv2(c, XI_SHUFB(), b, x), one)
    if n == 2 {
        xv_done(c, d, low)
        return true
    }
    let high = xvblend(c, XW_BLENDB(), xv2(c, XI_SHUFB(), e, x), xv2(c, XI_SHUFB(), f, x), one)
    xv_done(c, d, xvblend(c, XW_BLENDB(), low, high, xvshift(c, 2, 6, x, 2)))
    return true
}

// Operations that are one instruction, whose operand may come from memory
fn xl_vsimple(mut c: X64, m: Ir, v: int, d: int) -> bool {
    let op = m.ins.op[v]
    let shape = m.ins.k[v] & 3
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    mut w = 0
    if op == O_VADD() { w = xv_add(shape) }
    else if op == O_VAND() { w = XI_AND() }
    else if op == O_VOR() { w = XI_OR() }
    else if op == O_VXOR() { w = XI_XOR() }
    else if op == O_VMUL() && (shape == 1 || shape == 2) { w = if shape == 1 { XI_MULW() } else { XI_MULD() } }
    else if op == O_VMULW() { w = XI_MULUDQ() }
    else if op == O_VCMEQ() { w = xv_eq(shape) }
    else if op >= O_VSMIN() && op <= O_VUMAX() { w = xv_mm(op - O_VSMIN(), shape) }
    if w != 0 {
        xl_ftwo_swap(c, m, xw_int(w), d, 16, a, b)
        return true
    }
    if op == O_VSUB() { w = xv_sub(shape) }
    else if op == O_VCMGT() { w = xv_gt(shape) }
    else if op == O_VZIP1() || op == O_VZIP2() { w = xv_zip(op - O_VZIP1(), shape) }
    if w != 0 {
        xl_ftwo(c, m, xw_int(w), d, 16, a, b)
        return true
    }
    if op == O_VABS() && shape < 3 {
        xl_vone(c, m, xw_int1(0x21C + shape), d, a)
        return true
    }
    if (op == O_VSXTL() || op == O_VUXTL()) && m.ins.x[v] == 0 {
        xl_arg(c, m, a, 16)
        xem_arg(c, xw_int1((if op == O_VUXTL() { 0x230 } else { 0x220 }) + (if shape == 0 { 0 } else if shape == 1 { 3 } else { 5 })), XR_D(), d, NONE(), NONE())
        return true
    }
    return false
}

fn xl_vmany(mut c: X64, m: Ir, v: int, d: int) {
    let op = m.ins.op[v]
    let shape = m.ins.k[v] & 3
    if op == O_VUADALP() && shape == 2 {
        let bytes = xl_byte_sums(c, m, m.ins.b[v])
        if bytes >= 0 {
            let acc = if xl_is_zero(m, m.ins.a[v]) { NONE() } else { xl_reg(c, m, m.ins.a[v]) }
            xv_done(c, d, xv_plus(c, 3, acc, xv2(c, XI_SADBW(), xl_reg(c, m, bytes), xl_literal(c, 0, 0))))
            return
        }
    }
    let x = m.ins.x[v]
    let a = xl_reg(c, m, m.ins.a[v])
    let b = if m.ins.b[v] >= 0 { xl_reg(c, m, m.ins.b[v]) } else { NONE() }
    let e = if m.ins.c[v] >= 0 { xl_reg(c, m, m.ins.c[v]) } else { NONE() }
    mut r = 0
    if op == O_VMUL() && shape == 3 { r = xv_mul_wide(c, m, a, b, m.ins.b[v]) }
    else if op == O_VMUL() { r = xv_mul(c, shape, a, b) }
    else if op == O_VMLA() { r = xv2(c, xv_add(shape), e, xv_mul(c, shape, a, b)) }
    else if op == O_VNOT() { r = xv_not(c, a) }
    else if op == O_VBSL() {
        if xl_is_zero(m, m.ins.b[v]) { r = xv2(c, XI_ANDN(), a, e) }
        else if xl_is_mask(m, m.ins.a[v]) { r = xvblend(c, XW_BLENDB(), e, b, a) }
        else { r = xv2(c, XI_OR(), xv2(c, XI_AND(), a, b), xv2(c, XI_ANDN(), a, e)) }
    }
    else if op >= O_VSHL() && op <= O_VSAR() { r = xv_shifted(c, op, shape, a, x & ((8 << shape) - 1)) }
    else if op >= O_VCMGE() && op <= O_VCMHS() { r = xv_compare(c, op, shape, a, b) }
    else if op == O_VNEG() { r = xv2(c, xv_sub(shape), xl_literal(c, 0, 0), a) }
    else if op == O_VABS() { r = xvblend(c, xw_blendf(1), a, xv2(c, xv_sub(3), xl_literal(c, 0, 0), a), a) }
    else if op == O_VTBL() { r = xv2(c, XI_SHUFB(), a, if xl_picks(m, m.ins.b[v]) { b } else { xv2(c, 0x8001DC, b, xvs(c, 0, 0x70)) }) }
    else if op == O_VUZP1() || op == O_VUZP2() { r = xv_unzip(c, op == O_VUZP2(), shape, a, b) }
    else if op == O_VREV() { r = xv_reversed(c, shape, a, x) }
    else if op == O_VCNT() { r = xv_counted(c, a) }
    else if op == O_VEXTQ() { r = if (x & 15) == 0 { a } else { xv(c, XW_PALIGNR(), b, a, x & 15) } }
    else if op == O_VSXTL() || op == O_VUXTL() {
        // The upper half
        if op == O_VUXTL() { r = xv2(c, xv_zip(1, shape), a, xl_literal(c, 0, 0)) }
        else { r = xv1(c, 0x220 + (if shape == 0 { 0 } else if shape == 1 { 3 } else { 5 }), xv(c, XW_PSHUFD(), NONE(), a, 0xEE)) }
    }
    else if op == O_VXTN() && shape < 2 && xl_is_mask(m, m.ins.a[v]) && (b < 0 || xl_is_mask(m, m.ins.b[v])) {
        // All ones and 0 survive saturation
        r = xv2(c, if shape == 0 { XI_PACKSSWB() } else { XI_PACKSSDW() }, a, if b >= 0 { b } else { xl_literal(c, 0, 0) })
    }
    else if op == O_VXTN() { r = xv_trunc(c, shape, a, b) }
    else if op == O_VSHRN() { r = xv_trunc(c, shape, xvshift(c, shape + 1, 2, a, x), NONE()) }
    else if op == O_VADDP() {
        if shape == 1 || shape == 2 { r = xv2(c, 0x200 + shape, a, b) }
        else { r = xv2(c, xv_add(shape), xv_unzip(c, false, shape, a, b), xv_unzip(c, true, shape, a, b)) }
    }
    else if op == O_VSDOT() || op == O_VUDOT() {
        let uns = op == O_VUDOT()
        let ka = xl_same_byte(m, m.ins.a[v])
        let kb = xl_same_byte(m, m.ins.b[v])
        let k = if kb <= 255 { kb } else { ka }
        let sum = if xl_is_zero(m, m.ins.c[v]) { NONE() } else { e }
        let near = if uns || k < 128 { k } else { k - 256 }
        if k <= 255 && near > 0 - 128 && near <= (if uns { 64 } else { 127 }) { r = xv_dot_number(c, uns, if kb <= 255 { a } else { b }, near, sum) }
        else { r = xv_dot(c, uns, a, b, sum) }
    }
    else if op == O_VSITOF() || op == O_VUITOF() { r = xv_from_int(c, shape, op == O_VUITOF(), a) }
    else if op == O_VFEXT() { r = xv(c, XW_CVTPS2PD(), NONE(), if x == 1 { xv2(c, 0x16D, a, a) } else { a }, 0) }
    else if op == O_VFCUT() {
        r = xv(c, XW_CVTPD2PS(), NONE(), a, 0)
        if b >= 0 { r = xv2(c, 0x16C, r, xv(c, XW_CVTPD2PS(), NONE(), b, 0)) }
    }
    else if op >= O_VSQADD() && op <= O_VUQSUB() {
        r = xv_saturated(c, op, shape, a, b)
        if c.sel.qc != 0 { xv_stick(c, r, xv2(c, if op == O_VSQSUB() || op == O_VUQSUB() { xv_sub(shape) } else { xv_add(shape) }, a, b)) }
    }
    else if op >= O_VSQXTN() && op <= O_VSQXTUN() {
        r = xv_narrowed(c, op, shape, a, b)
        if c.sel.qc != 0 {
            // Cut off, a number can look like its limit by chance: the result is made wide again
            let w = (if op == O_VSQXTN() { 0x220 } else { 0x230 }) + (if shape == 0 { 0 } else if shape == 1 { 3 } else { 5 })
            xv_stick(c, xv1(c, w, r), a)
            if b >= 0 { xv_stick(c, xv1(c, w, xv(c, XW_PSHUFD(), NONE(), r, 0xEE)), b) }
        }
    }
    else if op == O_VSMULL() || op == O_VUMULL() { r = xv_product(c, op == O_VUMULL(), shape, a, b, x) }
    else if op == O_VSADALP() || op == O_VUADALP() { r = xv_pairs(c, op == O_VUADALP(), shape, if xl_is_zero(m, m.ins.a[v]) { NONE() } else { a }, b) }
    else { die("the x86-64 back end does not know this vector operation") }
    xv_done(c, d, r)
}
