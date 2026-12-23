// Arithmetic of the machine on constants: what docs/ir.md says every integer
// operation gives, for the optimiser. Values of i32 are kept sign extended.

fn MIN64() -> int { return 1 << 63 }
fn MAX64() -> int { return (0 - 1) ^ (1 << 63) }

fn sx32(x: int) -> int { return (x << 32) >> 32 }
fn zx32(x: int) -> int { return x & 4294967295 }
fn norm(ty: int, x: int) -> int { if ty == T_I32() { return sx32(x) } ; return x }
fn width(ty: int) -> int { if ty == T_I32() { return 32 } ; return 64 }

// Unsigned forms of shift and division; 0 <= n < 64
fn lsr(x: int, n: int) -> int {
    if n == 0 { return x }
    return ((x >> 1) & MAX64()) >> (n - 1)
}

fn udiv64(a: int, b: int) -> int {
    if b == 0 { return 0 }
    if b < 0 { return b2i(!ult(a, b)) }
    if a >= 0 { return a / b }
    // Half of the number fits; the quotient is then short by one at most
    let q = (lsr(a, 1) / b) << 1
    if !ult(a - q * b, b) { return q + 1 }
    return q
}

fn urem64(a: int, b: int) -> int { return a - udiv64(a, b) * b }

fn umulh64(a: int, b: int) -> int {
    let al = zx32(a)
    let ah = lsr(a, 32)
    let bl = zx32(b)
    let bh = lsr(b, 32)
    let mid = ah * bl + lsr(al * bl, 32)
    let low = al * bh + zx32(mid)
    return ah * bh + lsr(mid, 32) + lsr(low, 32)
}

fn smulh64(a: int, b: int) -> int {
    return umulh64(a, b) - ((a >> 63) & b) - ((b >> 63) & a)
}

fn popcnt64(x: int) -> int {
    mut n = 0
    mut v = x
    while v != 0 {
        v = v & (v - 1)
        n += 1
    }
    return n
}

// Exchanges neighbouring groups of s bits, m marks the lower ones
fn swap_bits(x: int, s: int, m: int) -> int { return (lsr(x, s) & m) + ((x & m) << s) }

fn bswap64(x: int) -> int {
    let a = swap_bits(x, 8, 71777214294589695)
    let b = swap_bits(a, 16, 281470681808895)
    return lsr(b, 32) + (b << 32)
}

fn rbit64(x: int) -> int {
    let a = swap_bits(x, 1, 6148914691236517205)
    let b = swap_bits(a, 2, 3689348814741910323)
    return bswap64(swap_bits(b, 4, 1085102592571150095))
}

fn is_pow2(x: int) -> bool { return x != 0 && (x & (x - 1)) == 0 }

// The low n bits set, 0 <= n <= 64
fn low_mask(n: int) -> int {
    if n >= 64 { return 0 - 1 }
    return (1 << n) - 1
}

// x cc y for the ten conditions; both of the same width, i32 sign extended
fn cond_holds(cc: int, x: int, y: int) -> bool {
    if cc == C_EQ() { return x == y }
    if cc == C_NE() { return x != y }
    if cc == C_LT() { return x < y }
    if cc == C_LE() { return x <= y }
    if cc == C_GT() { return x > y }
    if cc == C_GE() { return x >= y }
    if cc == C_ULT() { return ult(x, y) }
    if cc == C_ULE() { return !ult(y, x) }
    if cc == C_UGT() { return ult(y, x) }
    return !ult(x, y)
}

// The condition that holds when cc does not (integers only)
fn cond_not(cc: int) -> int {
    if cc <= C_NE() { return 1 - cc }
    if cc <= C_GE() { return 7 - cc }
    return 15 - cc
}

fn fold_shift(op: int, ty: int, a: int, count: int) -> int {
    let w = width(ty)
    let n = count & (w - 1)
    if op == O_SHL() { return norm(ty, a << n) }
    if op == O_SAR() { return a >> n }
    if n == 0 { return a }
    let u = if w == 32 { zx32(a) } else { a }
    if op == O_SHR() { return norm(ty, lsr(u, n)) }
    return norm(ty, lsr(u, n) + (u << (w - n)))
}

fn fold_div(op: int, ty: int, a: int, b: int) -> int {
    if op == O_SDIV() || op == O_SREM() {
        // MIN / -1 does not fit; by the contract it wraps
        let q = if b == 0 { 0 } else if b == 0 - 1 { norm(ty, 0 - a) } else { a / b }
        if op == O_SDIV() { return q }
        return norm(ty, a - q * b)
    }
    let x = if ty == T_I32() { zx32(a) } else { a }
    let y = if ty == T_I32() { zx32(b) } else { b }
    if op == O_UDIV() { return norm(ty, udiv64(x, y)) }
    return norm(ty, urem64(x, y))
}

// Integer operations with two operands
fn fold_bin(op: int, ty: int, a: int, b: int) -> int {
    if op == O_ADD() { return norm(ty, a + b) }
    if op == O_SUB() { return norm(ty, a - b) }
    if op == O_MUL() { return norm(ty, a * b) }
    if op == O_AND() { return a & b }
    if op == O_OR() { return bor(a, b) }
    if op == O_XOR() { return a ^ b }
    if op >= O_SHL() && op <= O_ROR() { return fold_shift(op, ty, a, b) }
    if op >= O_SDIV() && op <= O_UREM() { return fold_div(op, ty, a, b) }
    if op == O_SMULH() {
        if ty == T_I32() { return (a * b) >> 32 }
        return smulh64(a, b)
    }
    if op == O_UMULH() {
        if ty == T_I32() { return sx32(lsr(zx32(a) * zx32(b), 32)) }
        return umulh64(a, b)
    }
    if op == O_SMIN() { return min2(a, b) }
    if op == O_SMAX() { return max2(a, b) }
    if op == O_UMIN() { if ult(a, b) { return a } ; return b }
    if ult(a, b) { return b }
    return a
}

// Integer operations with one operand; `from` is the type of the operand
fn fold_un(op: int, ty: int, a: int) -> int {
    if op == O_NEG() { return norm(ty, 0 - a) }
    if op == O_NOT() { return a ^ (0 - 1) }
    if op == O_ABS() { if a < 0 { return norm(ty, 0 - a) } ; return a }
    if op == O_SEXT8() { return (a << 56) >> 56 }
    if op == O_SEXT16() { return (a << 48) >> 48 }
    if op == O_ZEXT8() { return a & 255 }
    if op == O_ZEXT16() { return a & 65535 }
    if op == O_SEXT() { return a }
    if op == O_ZEXT() { return zx32(a) }
    if op == O_TRUNC() { return sx32(a) }
    if ty == T_I32() {
        let u = zx32(a)
        if op == O_CLZ() { return clz64(u) - 32 }
        if op == O_CTZ() { if u == 0 { return 32 } ; return ctz64(u) }
        if op == O_POPCNT() { return popcnt64(u) }
        if op == O_BSWAP() { return sx32(lsr(bswap64(u), 32)) }
        return sx32(lsr(rbit64(u), 32))
    }
    if op == O_CLZ() { return clz64(a) }
    if op == O_CTZ() { return ctz64(a) }
    if op == O_POPCNT() { return popcnt64(a) }
    if op == O_BSWAP() { return bswap64(a) }
    return rbit64(a)
}

// Does the exact result of a checked operation fit?
fn fold_fits(op: int, ty: int, a: int, b: int) -> bool {
    if op == O_SADDT() || op == O_SSUBT() || op == O_SMULT() {
        if op == O_SMULT() {
            if ty == T_I32() { return sx32(a * b) == a * b }
            return smulh64(a, b) == (a * b) >> 63
        }
        let r = if op == O_SADDT() { a + b } else { a - b }
        if ty == T_I32() { return sx32(r) == r }
        if op == O_SADDT() { return ((a ^ r) & (b ^ r)) >= 0 }
        return ((a ^ b) & (a ^ r)) >= 0
    }
    let x = if ty == T_I32() { zx32(a) } else { a }
    let y = if ty == T_I32() { zx32(b) } else { b }
    if op == O_USUBT() { return !ult(x, y) }
    if ty == T_I32() {
        let r = if op == O_UADDT() { x + y } else { x * y }
        return lsr(r, 32) == 0
    }
    if op == O_UADDT() { return !ult(x + y, x) }
    return umulh64(x, y) == 0
}
