
// ===========================================================================
// Deterministic PRNG: SplitMix64 + Xoshiro256** + Fisher-Yates (#268)
// ===========================================================================

fn _lshr64(x: int, k: int) -> int {
    if k <= 0 { return x }
    if k >= 64 { return 0 }
    let mask = (1 << (64 - k)) - 1
    return (x >> k) & mask
}

fn _rotl64(x: int, k: int) -> int {
    let l = x << k
    let r = _lshr64(x, 64 - k)
    return l ^ r
}

fn _splitmix64(x0: int) -> int {
    mut z = x0
    z = (z ^ _lshr64(z, 30)) * (-4658895280553007687)
    z = (z ^ _lshr64(z, 27)) * (-7723592293110705685)
    return z ^ _lshr64(z, 31)
}

struct Rng {
    s0: int,
    s1: int,
    s2: int,
    s3: int
}

/// Seeds a deterministic Xoshiro256** PRNG using 4 SplitMix64 rounds.
pub fn rng_seed(seed: int) -> Rng {
    let inc = -7046029254386353131
    let a = seed + inc
    let b = a + inc
    let c = b + inc
    let d = c + inc
    return Rng {
        s0: _splitmix64(a),
        s1: _splitmix64(b),
        s2: _splitmix64(c),
        s3: _splitmix64(d)
    }
}

/// Advances `r` and returns a pseudo-random 64-bit integer.
pub fn rng_next_u64(mut r: Rng) -> int {
    let res = _rotl64(r.s1 * 5, 7) * 9
    let t = r.s1 << 17
    r.s2 = r.s2 ^ r.s0
    r.s3 = r.s3 ^ r.s1
    r.s1 = r.s1 ^ r.s2
    r.s0 = r.s0 ^ r.s3
    r.s2 = r.s2 ^ t
    r.s3 = _rotl64(r.s3, 45)
    return res
}

/// Returns a pseudo-random integer in `[lo, hi)` (returns `lo` if `hi <= lo`).
pub fn rng_range(mut r: Rng, lo: int, hi: int) -> int {
    if hi <= lo { return lo }
    let span = hi - lo
    if span < 0 {
        // Wider than half of all integers: at least every second draw fits
        mut w = rng_next_u64(r)
        while w < lo || w >= hi { w = rng_next_u64(r) }
        return w
    }
    let v = rng_next_u64(r) & 9223372036854775807
    return lo + (v % span)
}

/// Returns a uniform pseudo-random float in `[0.0, 1.0)`.
pub fn rng_next_f64(mut r: Rng) -> float {
    let bits = _lshr64(rng_next_u64(r), 11)
    return float(bits) / 9007199254740992.0
}

/// Shuffles `a[0..n]` in-place using Fisher-Yates.
pub fn rng_shuffle_i64(mut r: Rng, mut a: i64_buf, n0: int) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    if n <= 1 { return 0 }
    mut i = n - 1
    while i > 0 {
        let j = rng_range(r, 0, i + 1)
        let tmp = a[i]
        a[i] = a[j]
        a[j] = tmp
        i -= 1
    }
    return 0
}
