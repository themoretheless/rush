// Comprehensive tests for packages/rand (PRNG vectors, CSPRNG RFC 8439, ranges,
// distributions, Fisher-Yates, reservoir sampling, Vose Alias Table, strings, OS entropy)

fn t_is_hex(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return 1 }
    if ch >= 97 && ch <= 102 { return 1 }
    return 0
}

fn t_is_alnum(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return 1 }
    if ch >= 65 && ch <= 90 { return 1 }
    if ch >= 97 && ch <= 122 { return 1 }
    return 0
}

fn t_is_b64url(ch: int) -> int {
    if t_is_alnum(ch) != 0 { return 1 }
    if ch == 45 || ch == 95 { return 1 }
    return 0
}

fn t_check_str_chars(s: str, mode: int) -> int {
    let n = len(s)
    mut b = u8_buf(n + 2)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        let ch = b[i] & 255
        if mode == 0 && t_is_hex(ch) == 0 { return 0 }
        if mode == 1 && t_is_alnum(ch) == 0 { return 0 }
        if mode == 2 && t_is_b64url(ch) == 0 { return 0 }
        i += 1
    }
    return 1
}

fn test_prng_vectors() -> int {
    // SplitMix64(0)
    mut sm = splitmix64_new(0)
    if splitmix64_next_u64(sm) != rand_u64(3793791033, 2065550767) { return 10 }
    if splitmix64_next_u64(sm) != rand_u64(1853398634, 2713282036) { return 11 }
    if splitmix64_next_u64(sm) != rand_u64(113532184, 2148091215) { return 12 }
    if splitmix64_next_u64(sm) != rand_u64(4169906344, 1917616620) { return 13 }

    // Xoshiro256++(0)
    mut xo = xoshiro_new(0)
    if xoshiro_next_u64(xo) != rand_u64(1394040161, 1225466847) { return 20 }
    if xoshiro_next_u64(xo) != rand_u64(1641705277, 3280000263) { return 21 }
    if xoshiro_next_u64(xo) != rand_u64(1544544145, 3969547260) { return 22 }
    if xoshiro_next_u64(xo) != rand_u64(49201036, 1002331674) { return 23 }

    // Xoshiro256++ jump / long_jump / fork
    mut xj = xoshiro_new(0)
    xoshiro_jump(xj)
    if xoshiro_next_u64(xj) != rand_u64(554160703, 1400918923) { return 24 }

    mut xlj = xoshiro_new(0)
    xoshiro_long_jump(xlj)
    if xoshiro_next_u64(xlj) != rand_u64(1888033201, 1207405299) { return 25 }

    mut parent = rng_new(0)
    mut child = rng_fork(parent)
    if xoshiro_next_u64(child) != rand_u64(1394040161, 1225466847) { return 26 }
    if xoshiro_next_u64(parent) != rand_u64(554160703, 1400918923) { return 27 }

    // PCG32(seed=42, stream=54) official reference outputs
    mut pcg = pcg32_new(42, 54)
    if pcg32_next_u32(pcg) != 2707161783 { return 30 } // 0xa15c02b7
    if pcg32_next_u32(pcg) != 2068313097 { return 31 } // 0x7b47f409
    if pcg32_next_u32(pcg) != 3122475824 { return 32 } // 0xba1d3330
    if pcg32_next_u32(pcg) != 2211639955 { return 33 } // 0x83d2f293
    if pcg32_next_u32(pcg) != 3215226955 { return 34 } // 0xbfa4784b
    if pcg32_next_u32(pcg) != 3421331566 { return 35 } // 0xcbed606e

    // Zero-state guard
    mut zs = xoshiro_from_state(0, 0, 0, 0)
    if zs.s0 == 0 && zs.s1 == 0 && zs.s2 == 0 && zs.s3 == 0 { return 36 }
    return 0
}

fn test_csprng_vectors() -> int {
    // RFC 8439 §2.3.2 ChaCha20 block test vector
    mut key = u8_buf(32)
    mut i = 0
    while i < 32 { key[i] = i; i += 1 }
    mut nonce = u8_buf(12)
    nonce[3] = 9   // 0x00000009 LE
    nonce[7] = 74  // 0x0000004a LE
    mut c1 = csprng_from_key_nonce(key, nonce, 1)
    mut blk = u8_buf(64)
    if csprng_fill_bytes(c1, blk, 0, 64) != 64 { return 40 }
    // First 8 bytes: 10 f1 e7 e4 d1 3b 59 15
    if (blk[0] & 255) != 16 || (blk[1] & 255) != 241 || (blk[2] & 255) != 231 || (blk[3] & 255) != 228 { return 41 }
    if (blk[4] & 255) != 209 || (blk[5] & 255) != 59 || (blk[6] & 255) != 89 || (blk[7] & 255) != 21 { return 42 }
    // Last 4 bytes: a2 50 3c 4e
    if (blk[60] & 255) != 162 || (blk[61] & 255) != 80 || (blk[62] & 255) != 60 || (blk[63] & 255) != 78 { return 43 }

    // Unaligned multi-chunk fill must match single-shot stream byte-for-byte
    mut ca = csprng_from_seed(key)
    mut cb = csprng_from_seed(key)
    mut full = u8_buf(200)
    mut chunked = u8_buf(200)
    csprng_fill_bytes(ca, full, 0, 200)
    csprng_fill_bytes(cb, chunked, 0, 17)
    csprng_fill_bytes(cb, chunked, 17, 63)
    csprng_fill_bytes(cb, chunked, 80, 120)
    i = 0
    while i < 200 {
        if (full[i] & 255) != (chunked[i] & 255) { return 44 }
        i += 1
    }

    // Reseed diverges stream
    mut cr1 = csprng_from_u64(12345)
    mut cr2 = csprng_from_u64(12345)
    mut ent = u8_buf(32); buf_fill(ent, 99)
    csprng_reseed(cr2, ent)
    if csprng_next_u64(cr1) == csprng_next_u64(cr2) { return 45 }

    // Zeroize wipes key, nonce, buffer
    csprng_zeroize(cr2)
    if cr2.key[0] != 0 || cr2.key[7] != 0 || cr2.pos != 64 { return 46 }
    return 0
}

fn test_ranges_and_floats() -> int {
    mut rng = rng_new(987654321)
    mut sum = 0.0
    mut i = 0
    while i < 4000 {
        let f = rng_f64(rng)
        if f < 0.0 || f >= 1.0 { return 50 }
        let fo = rng_f64_open(rng)
        if fo <= 0.0 || fo >= 1.0 { return 51 }
        sum = sum + f
        i += 1
    }
    let mean = sum / 4000.0
    if mean < 0.47 || mean > 0.53 { return 52 }

    // Unbiased histogram on [0, 7)
    mut hist = i64_buf(7)
    i = 0
    while i < 7000 {
        let v = rng_below(rng, 7)
        if v < 0 || v >= 7 { return 53 }
        hist[v] = hist[v] + 1
        i += 1
    }
    i = 0
    while i < 7 {
        if hist[i] < 850 || hist[i] > 1150 { return 54 }
        i += 1
    }

    // Signed negative-to-positive and inclusive ranges
    i = 0
    while i < 1000 {
        let a = rng_range(rng, -10, 10)
        if a < -10 || a >= 10 { return 55 }
        let b = rng_range_inclusive(rng, 1, 6)
        if b < 1 || b > 6 { return 56 }
        i += 1
    }

    // Huge span where (hi - lo) overflows signed i64
    let lo_big = 0 - 4611686018427387904
    let hi_big = 4611686018427387904
    i = 0
    while i < 200 {
        let u = rng_range(rng, lo_big, hi_big)
        if u < lo_big || u >= hi_big { return 57 }
        i += 1
    }

    // Bytes helper
    mut b = u8_buf(37)
    if rng_fill_bytes(rng, b, 0, 37) != 37 { return 58 }
    return 0
}

fn test_distributions_continuous() -> int {
    mut rng = rng_new(2026)
    let n = 4000
    let nf = float(n)

    // Normal(10, 2)
    mut s1 = 0.0
    mut s2 = 0.0
    mut i = 0
    while i < n {
        let x = rand_normal(rng, 10.0, 2.0)
        s1 = s1 + x
        s2 = s2 + (x - 10.0) * (x - 10.0)
        i += 1
    }
    let nm = s1 / nf
    let nsd = sqrt(s2 / nf)
    if nm < 9.75 || nm > 10.25 { return 60 }
    if nsd < 1.80 || nsd > 2.20 { return 61 }

    // Exponential(lambda=2) -> mean 0.5
    mut se = 0.0
    i = 0
    while i < n {
        let x = rand_exponential(rng, 2.0)
        if x < 0.0 { return 62 }
        se = se + x
        i += 1
    }
    let em = se / nf
    if em < 0.43 || em > 0.57 { return 63 }

    // Gamma(0.5, 2.0) -> mean 1.0; Gamma(3.0, 2.0) -> mean 6.0
    mut sg1 = 0.0
    mut sg2 = 0.0
    i = 0
    while i < n {
        let g1 = rand_gamma(rng, 0.5, 2.0)
        let g2 = rand_gamma(rng, 3.0, 2.0)
        if g1 <= 0.0 || g2 <= 0.0 { return 64 }
        sg1 = sg1 + g1
        sg2 = sg2 + g2
        i += 1
    }
    if sg1 / nf < 0.85 || sg1 / nf > 1.15 { return 65 }
    if sg2 / nf < 5.60 || sg2 / nf > 6.40 { return 66 }

    // Beta(2, 5) -> mean 2/7 ≈ 0.2857
    mut sb = 0.0
    i = 0
    while i < n {
        let bx = rand_beta(rng, 2.0, 5.0)
        if bx < 0.0 || bx > 1.0 { return 67 }
        sb = sb + bx
        i += 1
    }
    if sb / nf < 0.25 || sb / nf > 0.32 { return 68 }
    return 0
}

fn test_distributions_more() -> int {
    mut rng = rng_new(314159)
    let n = 4000
    let nf = float(n)

    // Poisson(4.0) and Poisson(50.0)
    mut sp1 = 0
    mut sp2 = 0
    mut i = 0
    while i < n {
        let p1 = rand_poisson(rng, 4.0)
        let p2 = rand_poisson(rng, 50.0)
        if p1 < 0 || p2 < 0 { return 70 }
        sp1 += p1
        sp2 += p2
        i += 1
    }
    let pm1 = float(sp1) / nf
    let pm2 = float(sp2) / nf
    if pm1 < 3.7 || pm1 > 4.3 { return 71 }
    if pm2 < 49.0 || pm2 > 51.0 { return 72 }

    // Binomial(20, 0.3) -> mean 6.0; Binomial(100, 0.08) -> mean 8.0 (waiting-time path)
    mut sbi1 = 0
    mut sbi2 = 0
    i = 0
    while i < n {
        sbi1 += rand_binomial(rng, 20, 0.3)
        sbi2 += rand_binomial(rng, 100, 0.08)
        i += 1
    }
    if float(sbi1) / nf < 5.7 || float(sbi1) / nf > 6.3 { return 73 }
    if float(sbi2) / nf < 7.6 || float(sbi2) / nf > 8.4 { return 74 }

    // Geometric(0.25) -> mean (1-p)/p = 3.0
    mut sg = 0
    i = 0
    while i < n { sg += rand_geometric(rng, 0.25); i += 1 }
    if float(sg) / nf < 2.6 || float(sg) / nf > 3.4 { return 75 }

    // Pareto(2.0, 3.0) -> mean 3.0; Triangular(0, 10, 2) -> mean 4.0; LogNormal/Cauchy smoke
    mut spar = 0.0
    mut stri = 0.0
    i = 0
    while i < n {
        let pa = rand_pareto(rng, 2.0, 3.0)
        if pa < 2.0 { return 76 }
        spar = spar + pa
        let tr = rand_triangular(rng, 0.0, 10.0, 2.0)
        if tr < 0.0 || tr > 10.0 { return 77 }
        stri = stri + tr
        i += 1
    }
    if spar / nf < 2.6 || spar / nf > 3.5 { return 78 }
    if stri / nf < 3.7 || stri / nf > 4.3 { return 79 }

    let ln = rand_log_normal(rng, 0.0, 0.5)
    let cy = rand_cauchy(rng, 0.0, 1.0)
    if ln <= 0.0 || cy != cy { return 80 }
    return 0
}

fn test_shuffle_sample_alias_strings() -> int {
    mut rng = rng_new(777)

    // Fisher-Yates uniformity over all 6 permutations of [0, 1, 2]
    mut perms = i64_buf(6)
    mut arr = i64_buf(3)
    mut i = 0
    while i < 6000 {
        arr[0] = 0; arr[1] = 1; arr[2] = 2
        rand_shuffle_i64(rng, arr, 0, 3)
        mut idx = 0
        if arr[0] == 0 && arr[1] == 1 { idx = 0 }
        else if arr[0] == 0 && arr[1] == 2 { idx = 1 }
        else if arr[0] == 1 && arr[1] == 0 { idx = 2 }
        else if arr[0] == 1 && arr[1] == 2 { idx = 3 }
        else if arr[0] == 2 && arr[1] == 0 { idx = 4 }
        else { idx = 5 }
        perms[idx] = perms[idx] + 1
        i += 1
    }
    i = 0
    while i < 6 {
        if perms[i] < 850 || perms[i] > 1150 { return 90 }
        i += 1
    }

    // Sampling without replacement: 10 distinct indices from [0, 100)
    mut picks = i64_buf(10)
    if rand_sample_indices(rng, 100, 10, picks) != 10 { return 91 }
    i = 0
    while i < 10 {
        if picks[i] < 0 || picks[i] >= 100 { return 92 }
        mut j = i + 1
        while j < 10 {
            if picks[i] == picks[j] { return 93 }
            j += 1
        }
        i += 1
    }

    // Weighted sampling & Vose Alias Table on [1.0, 2.0, 7.0]
    mut w = f64_buf(3)
    w[0] = 1.0; w[1] = 2.0; w[2] = 7.0
    let tab = rand_alias_new(w, 3)
    if tab.valid != 1 { return 94 }
    mut ca = i64_buf(3)
    mut cw = i64_buf(3)
    i = 0
    while i < 10000 {
        ca[rand_alias_sample(rng, tab)] += 1
        cw[rand_weighted_index(rng, w, 3)] += 1
        i += 1
    }
    if ca[0] < 750 || ca[0] > 1250 || ca[1] < 1700 || ca[1] > 2300 || ca[2] < 6700 || ca[2] > 7300 { return 95 }
    if cw[0] < 750 || cw[0] > 1250 || cw[1] < 1700 || cw[1] > 2300 || cw[2] < 6700 || cw[2] > 7300 { return 96 }

    // Strings
    let hx = rand_hex(rng, 16)
    let an = rand_alnum(rng, 24)
    let ab = rand_from_alphabet(rng, "abc", 30)
    if len(hx) != 32 || t_check_str_chars(hx, 0) == 0 { return 97 }
    if len(an) != 24 || t_check_str_chars(an, 1) == 0 { return 98 }
    if len(ab) != 30 { return 99 }
    return 0
}

fn test_os_entropy() -> int {
    mut b = u8_buf(32)
    if rand_os_bytes(b, 0, 32) != 0 { return 100 }
    if rand_os_u64() == rand_os_u64() { return 101 }
    let r1 = rand_os_below(100)
    if r1 < 0 || r1 >= 100 { return 102 }
    let r2 = rand_os_range(-5, 5)
    if r2 < -5 || r2 >= 5 { return 103 }
    let rf = rand_os_f64()
    if rf < 0.0 || rf >= 1.0 { return 104 }

    let hx = rand_os_hex(16)
    let tok = rand_os_token_urlsafe(24)
    let an = rand_os_alnum(20)
    if len(hx) != 32 || t_check_str_chars(hx, 0) == 0 { return 105 }
    if len(tok) != 32 || t_check_str_chars(tok, 2) == 0 { return 106 }
    if len(an) != 20 || t_check_str_chars(an, 1) == 0 { return 107 }

    mut xo = rng_from_os()
    if xoshiro_next_u64(xo) == xoshiro_next_u64(xo) { return 108 }
    mut cs = csprng_from_os()
    if csprng_next_u64(cs) == csprng_next_u64(cs) { return 109 }
    csprng_zeroize(cs)
    return 0
}

fn run_all() -> int {
    mut rc = test_prng_vectors()
    if rc != 0 { return rc }
    rc = test_csprng_vectors()
    if rc != 0 { return rc }
    rc = test_ranges_and_floats()
    if rc != 0 { return rc }
    rc = test_distributions_continuous()
    if rc != 0 { return rc }
    rc = test_distributions_more()
    if rc != 0 { return rc }
    rc = test_shuffle_sample_alias_strings()
    if rc != 0 { return rc }
    rc = test_os_entropy()
    if rc != 0 { return rc }
    rc = test_words_and_flags()
    if rc != 0 { return rc }
    return test_shuffles_and_reservoir()
}

fn test_words_and_flags() -> int {
    // The reference PCG32: seed 42, stream 54
    mut p = pcg32_new(42, 54)
    if pcg32_next_u64(p) != (0xa15c02b7 << 32) + 0x7b47f409 { return 201 }

    if rand_u64_ge(-1, 1) != 1 || rand_u64_ge(1, -1) != 0 || rand_u64_ge(5, 5) != 1 { return 202 }
    if rand_u64_ge((1 << 32) + 1, (1 << 32) + 2) != 0 { return 203 }

    // A word is the upper half of what the same generator gives next
    mut a = rng_new(7)
    mut b = rng_new(7)
    if rng_next_u32(a) != ((rng_next_u64(b) >> 32) & 0xFFFFFFFF) { return 204 }
    if rng_bool(a) != ((rng_next_u64(b) >> 63) & 1) { return 205 }
    // A jump leaves both copies at the same place, and somewhere else
    mut c = rng_new(7)
    rng_jump(a)
    rng_next_u64(c)
    rng_next_u64(c)
    if rng_next_u64(a) == rng_next_u64(c) { return 206 }

    mut ones = 0
    mut flips = 0
    for i in irange(0, 4000) {
        ones += rng_bernoulli(a, 0.25)
        flips += rng_bool(a)
        let x = rng_f64_range(a, -3.0, 5.0)
        if x < -3.0 || x >= 5.0 { return 207 }
    }
    if ones < 800 || ones > 1200 || flips < 1800 || flips > 2200 { return 208 }
    if rng_bernoulli(a, 0.0) != 0 || rng_bernoulli(a, 1.0) != 1 { return 209 }

    // Four bytes at a time read the same stream as eight, across a block too
    mut key = u8_buf(32)
    for i in irange(0, 32) { key[i] = i }
    mut w = csprng_from_seed(key)
    mut q = csprng_from_seed(key)
    for i in irange(0, 20) {
        let lo = csprng_next_u32(w)
        let hi = csprng_next_u32(w)
        if (hi << 32) + lo != csprng_next_u64(q) { return 210 }
    }
    for i in irange(0, 500) {
        let r = csprng_range(w, -5, 7)
        let s = csprng_below(w, 3)
        let f = csprng_f64(w)
        if r < -5 || r >= 7 || s < 0 || s > 2 || f < 0.0 || f >= 1.0 { return 211 }
    }
    if csprng_range(w, 4, 4) != 4 || csprng_below(w, 1) != 0 || csprng_below(w, 0) != 0 { return 212 }
    // The whole signed range: its width does not fit into a number
    let lo = -9223372036854775807
    let any = csprng_range(w, lo, 9223372036854775807)
    if any < lo { return 213 }

    mut or_all = 0
    for i in irange(0, 64) {
        let v = rand_os_u32()
        if v < 0 || v > 0xFFFFFFFF { return 214 }
        or_all = or_all + v - (or_all & v)
    }
    if or_all != 0xFFFFFFFF { return 215 }
    return 0
}

fn test_shuffles_and_reservoir() -> int {
    mut g = rng_new(99)
    mut b = u8_buf(40)
    mut f = f64_buf(40)
    for i in irange(0, 40) { b[i] = i; f[i] = float(i) }
    if rand_shuffle_u8(g, b, 4, 30) != 0 || rand_shuffle_f64(g, f, 4, 30) != 0 { return 301 }
    mut sum_b = 0
    mut sum_f = 0.0
    mut moved = 0
    mut seen = i64_buf(40)
    for i in irange(0, 40) {
        sum_f += f[i] * f[i]
        seen[b[i]] = seen[b[i]] + 1
        if (i < 4 || i >= 34) && (b[i] != i || f[i] != float(i)) { return 302 }
        if b[i] != i { moved += 1 }
    }
    for i in irange(0, 40) { if seen[i] != 1 { return 303 } }
    if sum_f != 20540.0 || moved < 10 { return 304 }
    if rand_shuffle_u8(g, b, 11, 30) != -22 || rand_shuffle_u8(g, b, -1, 4) != -22 || rand_shuffle_f64(g, f, 0, 41) != -22 { return 305 }
    // An offset near the end of the numbers must not wrap around the check
    if rand_shuffle_u8(g, b, 9223372036854775807, 2) != -22 || rand_shuffle_f64(g, f, 9223372036854775807, 2) != -22 { return 306 }

    // Every element is picked about as often as any other
    mut src = i64_buf(10)
    for i in irange(0, 10) { src[i] = i }
    mut out = i64_buf(3)
    mut count = i64_buf(10)
    for i in irange(0, 3000) {
        if rand_reservoir_i64(g, src, 10, 3, out) != 3 { return 307 }
        if out[0] == out[1] || out[1] == out[2] || out[0] == out[2] { return 308 }
        for k in irange(0, 3) { count[out[k]] = count[out[k]] + 1 }
    }
    for i in irange(0, 10) { if count[i] < 750 || count[i] > 1050 { return 309 } }
    if rand_reservoir_i64(g, src, 11, 3, out) != -22 || rand_reservoir_i64(g, src, 2, 3, out) != -22 { return 310 }
    return 0
}

run_all()
