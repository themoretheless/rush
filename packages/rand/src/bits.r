// Bit primitives, exact 64-bit unsigned shifts/rotates, LE codecs, and unbiased range limits (Pure Rush)

// Builds an unsigned 64-bit integer from two unsigned 32-bit halves.
pub fn rand_u64(hi32: int, lo32: int) -> int {
    return ((hi32 & 4294967295) << 32) + (lo32 & 4294967295)
}

// Logical right shift for 64-bit values (Rush's >> is signed arithmetic shift on ARM64).
pub fn rand_lshr64(x: int, k: int) -> int {
    if k <= 0 { return x }
    if k >= 64 { return 0 }
    return ((x >> 1) & 9223372036854775807) >> (k - 1)
}

// 64-bit left rotate for 1 <= k <= 63 (disjoint bitfields, safe to combine with ^).
pub fn rand_rotl64(x: int, k: int) -> int {
    let s = k & 63
    if s == 0 { return x }
    return (x << s) ^ rand_lshr64(x, 64 - s)
}

// 32-bit unsigned right rotate returning value in [0, 0xFFFFFFFF].
pub fn rand_rotr32(x: int, k: int) -> int {
    let v = x & 4294967295
    let s = k & 31
    if s == 0 { return v }
    return ((v >> s) ^ ((v << (32 - s)) & 4294967295)) & 4294967295
}

// Exact 53-bit uniform float in [0.0, 1.0).
pub fn rand_u64_to_f64_unit(u: int) -> float {
    return float(rand_lshr64(u, 11)) * (1.0 / 9007199254740992.0)
}

// Strictly open 53-bit uniform float in (0.0, 1.0) — safe for log().
pub fn rand_u64_to_f64_open(u: int) -> float {
    return (float(rand_lshr64(u, 11)) + 0.5) * (1.0 / 9007199254740992.0)
}

pub fn rand_le_u32(b: u8_buf, off: int) -> int {
    return u8_le(b, off, 4) & 4294967295
}

pub fn rand_st_le_u32(mut b: u8_buf, off: int, v: int) -> int {
    u8_put_le(b, off, 4, v)
    return 0
}

pub fn rand_le_u64(b: u8_buf, off: int) -> int {
    return u8_le(b, off, 8)
}

pub fn rand_st_le_u64(mut b: u8_buf, off: int, v: int) -> int {
    u8_put_le(b, off, 8, v)
    return 0
}

// Rejection ceiling for unbiased modulo over 63-bit domain [0, 2^63).
// Returns largest multiple of bound minus 1 within [0, 2^63 - 1] (no overflow).
pub fn rand_unbiased_limit63(bound: int) -> int {
    if bound <= 1 { return 0 }
    let m = 9223372036854775807
    return m - (((m - bound) + 1) % bound)
}

// Unsigned 64-bit comparison helper: returns 1 if u_a >= u_b (treating both as u64).
pub fn rand_u64_ge(a: int, b: int) -> int {
    let ha = rand_lshr64(a, 32)
    let hb = rand_lshr64(b, 32)
    if ha != hb {
        if ha > hb { return 1 }
        return 0
    }
    let la = a & 4294967295
    let lb = b & 4294967295
    if la >= lb { return 1 }
    return 0
}
