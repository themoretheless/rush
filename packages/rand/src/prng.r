// Fast deterministic PRNGs: SplitMix64, Xoshiro256++ (with jump/long_jump/fork), PCG32 (Pure Rush)
// Plus unified ergonomic rng_* API backed by Xoshiro256++.

// ============================================================================
// SplitMix64 (Steele, Lea, Flood 2014) — ideal seed expander
// ============================================================================

struct SplitMix64 {
    pub state: int
}

pub fn splitmix64_new(seed: int) -> SplitMix64 {
    return SplitMix64 { state: seed }
}

pub fn splitmix64_next_u64(mut rng: SplitMix64) -> int {
    let gamma = rand_u64(2654435769, 2135587861) // 0x9e3779b97f4a7c15
    let m1 = rand_u64(3210233709, 484763065)     // 0xbf58476d1ce4e5b9
    let m2 = rand_u64(2496678331, 321982955)     // 0x94d049bb133111eb
    rng.state = rng.state + gamma
    mut z = rng.state
    z = (z ^ rand_lshr64(z, 30)) * m1
    z = (z ^ rand_lshr64(z, 27)) * m2
    return z ^ rand_lshr64(z, 31)
}

// ============================================================================
// Xoshiro256++ 1.0 (Blackman & Vigna 2019) — period 2^256 - 1
// ============================================================================

struct Xoshiro256pp {
    pub s0: int,
    pub s1: int,
    pub s2: int,
    pub s3: int
}

pub fn xoshiro_new(seed: int) -> Xoshiro256pp {
    mut sm = splitmix64_new(seed)
    let a = splitmix64_next_u64(sm)
    let b = splitmix64_next_u64(sm)
    let c = splitmix64_next_u64(sm)
    let d = splitmix64_next_u64(sm)
    return Xoshiro256pp { s0: a, s1: b, s2: c, s3: d }
}

pub fn xoshiro_from_state(s0: int, s1: int, s2: int, s3: int) -> Xoshiro256pp {
    if s0 == 0 && s1 == 0 && s2 == 0 && s3 == 0 {
        return xoshiro_new(1)
    }
    return Xoshiro256pp { s0: s0, s1: s1, s2: s2, s3: s3 }
}

pub fn xoshiro_next_u64(mut rng: Xoshiro256pp) -> int {
    let result = rand_rotl64(rng.s0 + rng.s3, 23) + rng.s0
    let t = rng.s1 << 17
    rng.s2 = rng.s2 ^ rng.s0
    rng.s3 = rng.s3 ^ rng.s1
    rng.s1 = rng.s1 ^ rng.s2
    rng.s0 = rng.s0 ^ rng.s3
    rng.s2 = rng.s2 ^ t
    rng.s3 = rand_rotl64(rng.s3, 45)
    return result
}

fn xoshiro_jump_poly(mut rng: Xoshiro256pp, j0: int, j1: int, j2: int, j3: int) -> int {
    mut ns0 = 0
    mut ns1 = 0
    mut ns2 = 0
    mut ns3 = 0
    mut w = 0
    while w < 4 {
        mut c = j0
        if w == 1 { c = j1 }
        else if w == 2 { c = j2 }
        else if w == 3 { c = j3 }
        mut b = 0
        while b < 64 {
            if (rand_lshr64(c, b) & 1) != 0 {
                ns0 = ns0 ^ rng.s0
                ns1 = ns1 ^ rng.s1
                ns2 = ns2 ^ rng.s2
                ns3 = ns3 ^ rng.s3
            }
            let _skip = xoshiro_next_u64(rng)
            b += 1
        }
        w += 1
    }
    rng.s0 = ns0
    rng.s1 = ns1
    rng.s2 = ns2
    rng.s3 = ns3
    return 0
}

// Advances state by 2^128 calls — creates up to 2^128 non-overlapping sub-sequences.
pub fn xoshiro_jump(mut rng: Xoshiro256pp) -> int {
    return xoshiro_jump_poly(
        rng,
        rand_u64(403621587, 1023216314),   // 0x180ec6d33cfd0aba
        rand_u64(3584430694, 4039719212),  // 0xd5a61266f0c9392c
        rand_u64(2841126424, 3762276778),  // 0xa9582618e03fc9aa
        rand_u64(967564357, 699491868)     // 0x39abdc4529b1661c
    )
}

// Advances state by 2^192 calls — creates up to 2^64 non-overlapping streams per node.
pub fn xoshiro_long_jump(mut rng: Xoshiro256pp) -> int {
    return xoshiro_jump_poly(
        rng,
        rand_u64(1994480958, 4278045631),  // 0x76e15d3efefdcbbf
        rand_u64(3305131588, 475148211),   // 0xc5004e441c522fb3
        rand_u64(2003894377, 2236539457),  // 0x77710069854ee241
        rand_u64(957389744, 718005813)     // 0x39109bb02acbe635
    )
}

// Forks an independent child stream (current state), jumping parent forward by 2^128.
pub fn xoshiro_fork(mut rng: Xoshiro256pp) -> Xoshiro256pp {
    mut child = Xoshiro256pp { s0: rng.s0, s1: rng.s1, s2: rng.s2, s3: rng.s3 }
    xoshiro_jump(rng)
    return child
}

pub fn xoshiro_fill_bytes(mut rng: Xoshiro256pp, mut dst: u8_buf, off: int, n: int) -> int {
    if n < 0 || off < 0 || off + n > len(dst) { return -22 }
    mut pos = 0
    while pos + 8 <= n {
        let u = xoshiro_next_u64(rng)
        rand_st_le_u64(dst, off + pos, u)
        pos += 8
    }
    if pos < n {
        mut u = xoshiro_next_u64(rng)
        while pos < n {
            dst[off + pos] = u & 255
            u = rand_lshr64(u, 8)
            pos += 1
        }
    }
    return n
}

// ============================================================================
// PCG32 (O'Neill PCG-XSH-RR 64/32) — classic compact deterministic PRNG
// ============================================================================

struct Pcg32 {
    pub state: int,
    pub inc: int
}

pub fn pcg32_next_u32(mut rng: Pcg32) -> int {
    let mult = rand_u64(1481765933, 1284865837) // 6364136223846793005
    let old = rng.state
    rng.state = old * mult + rng.inc
    let xorshifted = rand_lshr64(rand_lshr64(old, 18) ^ old, 27) & 4294967295
    let rot = rand_lshr64(old, 59) & 31
    return rand_rotr32(xorshifted, rot)
}

pub fn pcg32_new(seed: int, stream: int) -> Pcg32 {
    mut rng = Pcg32 { state: 0, inc: (stream << 1) ^ 1 }
    let _s0 = pcg32_next_u32(rng)
    rng.state = rng.state + seed
    let _s1 = pcg32_next_u32(rng)
    return rng
}

pub fn pcg32_next_u64(mut rng: Pcg32) -> int {
    let hi = pcg32_next_u32(rng)
    let lo = pcg32_next_u32(rng)
    return (hi << 32) + lo
}

// ============================================================================
// Unified ergonomic rng_* API backed by Xoshiro256++
// ============================================================================

pub fn rng_new(seed: int) -> Xoshiro256pp {
    return xoshiro_new(seed)
}

pub fn rng_next_u64(mut rng: Xoshiro256pp) -> int {
    return xoshiro_next_u64(rng)
}

pub fn rng_next_u32(mut rng: Xoshiro256pp) -> int {
    return rand_lshr64(xoshiro_next_u64(rng), 32) & 4294967295
}

pub fn rng_bool(mut rng: Xoshiro256pp) -> int {
    return rand_lshr64(xoshiro_next_u64(rng), 63) & 1
}

pub fn rng_f64(mut rng: Xoshiro256pp) -> float {
    return rand_u64_to_f64_unit(xoshiro_next_u64(rng))
}

pub fn rng_f64_open(mut rng: Xoshiro256pp) -> float {
    return rand_u64_to_f64_open(xoshiro_next_u64(rng))
}

pub fn rng_f64_range(mut rng: Xoshiro256pp, lo: float, hi: float) -> float {
    return lo + rng_f64(rng) * (hi - lo)
}

pub fn rng_bernoulli(mut rng: Xoshiro256pp, p: float) -> int {
    if p <= 0.0 { return 0 }
    if p >= 1.0 { return 1 }
    if rng_f64(rng) < p { return 1 }
    return 0
}

// Strictly unbiased uniform integer in [0, bound) via rejection sampling.
// Returns 0 when bound <= 1.
pub fn rng_below(mut rng: Xoshiro256pp, bound: int) -> int {
    if bound <= 1 { return 0 }
    let limit = rand_unbiased_limit63(bound)
    while 1 == 1 {
        let r = xoshiro_next_u64(rng) & 9223372036854775807
        if r <= limit { return r % bound }
    }
    return 0
}

// Strictly unbiased uniform integer in [lo, hi).
// Handles full signed 64-bit spans (where hi - lo overflows i64) without overflow.
pub fn rng_range(mut rng: Xoshiro256pp, lo: int, hi: int) -> int {
    if hi <= lo { return lo }
    let span = hi - lo
    if span > 0 {
        return lo + rng_below(rng, span)
    }
    while 1 == 1 {
        let u = xoshiro_next_u64(rng)
        if u >= lo && u < hi { return u }
    }
    return lo
}

// Strictly unbiased uniform integer in [lo, hi] (inclusive).
pub fn rng_range_inclusive(mut rng: Xoshiro256pp, lo: int, hi: int) -> int {
    if hi <= lo { return lo }
    let span = hi - lo
    if span > 0 && span < 9223372036854775807 {
        return lo + rng_below(rng, span + 1)
    }
    while 1 == 1 {
        let u = xoshiro_next_u64(rng)
        if u >= lo && u <= hi { return u }
    }
    return lo
}

pub fn rng_fill_bytes(mut rng: Xoshiro256pp, mut dst: u8_buf, off: int, n: int) -> int {
    return xoshiro_fill_bytes(rng, dst, off, n)
}

pub fn rng_jump(mut rng: Xoshiro256pp) -> int {
    return xoshiro_jump(rng)
}

pub fn rng_fork(mut rng: Xoshiro256pp) -> Xoshiro256pp {
    return xoshiro_fork(rng)
}
