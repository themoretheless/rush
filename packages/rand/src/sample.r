// Unbiased Fisher-Yates shuffling, reservoir sampling, Vose Alias Table, and random strings (Pure Rush)

// ============================================================================
// Fisher-Yates Shuffle (in-place, strictly unbiased)
// ============================================================================

pub fn rand_shuffle_i64(mut rng: Xoshiro256pp, mut buf: i64_buf, off: int, n: int) -> int {
    if n < 0 || off < 0 || off > len(buf) || n > len(buf) - off { return -22 }
    mut i = n - 1
    while i > 0 {
        let j = rng_below(rng, i + 1)
        let tmp = buf[off + i]
        buf[off + i] = buf[off + j]
        buf[off + j] = tmp
        i -= 1
    }
    return 0
}

pub fn rand_shuffle_f64(mut rng: Xoshiro256pp, mut buf: f64_buf, off: int, n: int) -> int {
    if n < 0 || off < 0 || off > len(buf) || n > len(buf) - off { return -22 }
    mut i = n - 1
    while i > 0 {
        let j = rng_below(rng, i + 1)
        let tmp = buf[off + i]
        buf[off + i] = buf[off + j]
        buf[off + j] = tmp
        i -= 1
    }
    return 0
}

pub fn rand_shuffle_u8(mut rng: Xoshiro256pp, mut buf: u8_buf, off: int, n: int) -> int {
    if n < 0 || off < 0 || off > len(buf) || n > len(buf) - off { return -22 }
    mut i = n - 1
    while i > 0 {
        let j = rng_below(rng, i + 1)
        let tmp = buf[off + i]
        buf[off + i] = buf[off + j]
        buf[off + j] = tmp
        i -= 1
    }
    return 0
}

// ============================================================================
// Sampling without replacement (Algorithm R reservoir sampling)
// ============================================================================

// Samples k distinct indices from [0, n) into out[0..k] in uniform random order.
// Returns k on success, or -22 on invalid bounds.
pub fn rand_sample_indices(mut rng: Xoshiro256pp, n: int, k: int, mut out: i64_buf) -> int {
    if n < 0 || k < 0 || k > n || k > len(out) { return -22 }
    mut i = 0
    while i < k {
        out[i] = i
        i += 1
    }
    while i < n {
        let j = rng_below(rng, i + 1)
        if j < k { out[j] = i }
        i += 1
    }
    rand_shuffle_i64(rng, out, 0, k)
    return k
}

// Uniformly samples k elements without replacement from src[0..n] into out[0..k].
pub fn rand_reservoir_i64(mut rng: Xoshiro256pp, src: i64_buf, n: int, k: int, mut out: i64_buf) -> int {
    if n < 0 || k < 0 || k > n || n > len(src) || k > len(out) { return -22 }
    mut i = 0
    while i < k {
        out[i] = src[i]
        i += 1
    }
    while i < n {
        let j = rng_below(rng, i + 1)
        if j < k { out[j] = src[i] }
        i += 1
    }
    return k
}

// ============================================================================
// Weighted discrete sampling (one-shot O(n) + Vose's Alias Method O(n)/O(1))
// ============================================================================

pub fn rand_weighted_index(mut rng: Xoshiro256pp, weights: f64_buf, n: int) -> int {
    if n <= 0 || n > len(weights) { return -1 }
    mut total = 0.0
    mut i = 0
    while i < n {
        if weights[i] > 0.0 { total = total + weights[i] }
        i += 1
    }
    if total <= 0.0 { return -1 }
    let r = rng_f64(rng) * total
    mut acc = 0.0
    mut last_pos = 0
    i = 0
    while i < n {
        let w = weights[i]
        if w > 0.0 {
            last_pos = i
            acc = acc + w
            if r < acc { return i }
        }
        i += 1
    }
    return last_pos
}

struct AliasTable {
    pub prob: f64_buf,
    pub alias: i64_buf,
    pub n: int,
    pub valid: int
}

// Builds a Vose Alias Table in O(n) time for O(1) weighted sampling.
pub fn rand_alias_new(weights: f64_buf, n: int) -> AliasTable {
    if n <= 0 || n > len(weights) {
        return AliasTable { prob: f64_buf(0), alias: i64_buf(0), n: 0, valid: 0 }
    }
    mut total = 0.0
    mut i = 0
    while i < n {
        if weights[i] > 0.0 { total = total + weights[i] }
        i += 1
    }
    if total <= 0.0 {
        return AliasTable { prob: f64_buf(0), alias: i64_buf(0), n: 0, valid: 0 }
    }

    mut prob = f64_buf(n)
    mut alias = i64_buf(n)
    mut scaled = f64_buf(n)
    mut small = i64_buf(n)
    mut large = i64_buf(n)
    mut sn = 0
    mut ln = 0
    let scale = float(n) / total
    i = 0
    while i < n {
        mut w = weights[i]
        if w < 0.0 { w = 0.0 }
        let s = w * scale
        scaled[i] = s
        if s < 1.0 {
            small[sn] = i
            sn += 1
        } else {
            large[ln] = i
            ln += 1
        }
        i += 1
    }

    while sn > 0 && ln > 0 {
        sn -= 1
        ln -= 1
        let less = small[sn]
        let more = large[ln]
        prob[less] = scaled[less]
        alias[less] = more
        scaled[more] = (scaled[more] + scaled[less]) - 1.0
        if scaled[more] < 1.0 {
            small[sn] = more
            sn += 1
        } else {
            large[ln] = more
            ln += 1
        }
    }
    while ln > 0 {
        ln -= 1
        prob[large[ln]] = 1.0
    }
    while sn > 0 {
        sn -= 1
        prob[small[sn]] = 1.0
    }
    return AliasTable { prob: prob, alias: alias, n: n, valid: 1 }
}

pub fn rand_alias_sample(mut rng: Xoshiro256pp, tab: AliasTable) -> int {
    if tab.valid == 0 || tab.n <= 0 { return -1 }
    let col = rng_below(rng, tab.n)
    if rng_f64(rng) < tab.prob[col] {
        return col
    }
    return tab.alias[col]
}

// ============================================================================
// Random strings & tokens (deterministic PRNG)
// ============================================================================

fn _rand_hex_nib(v: int) -> int {
    if v < 10 { return 48 + v }
    return 87 + v
}

pub fn rand_bytes_to_hex(src: u8_buf, off: int, n: int) -> str {
    if n <= 0 || off < 0 || off > len(src) || n > len(src) - off { return "" }
    mut out = u8_buf(n * 2)
    mut i = 0
    while i < n {
        let b = src[off + i] & 255
        out[i * 2] = _rand_hex_nib((b >> 4) & 15)
        out[i * 2 + 1] = _rand_hex_nib(b & 15)
        i += 1
    }
    return str_from_u8(out, 0, n * 2)
}

pub fn rand_hex(mut rng: Xoshiro256pp, n_bytes: int) -> str {
    if n_bytes <= 0 { return "" }
    mut b = u8_buf(n_bytes)
    rng_fill_bytes(rng, b, 0, n_bytes)
    return rand_bytes_to_hex(b, 0, n_bytes)
}

pub fn rand_from_alphabet(mut rng: Xoshiro256pp, alphabet: str, length: int) -> str {
    let al = len(alphabet)
    if al <= 0 || length <= 0 { return "" }
    mut ab = u8_buf(al + 2)
    u8_write_str(ab, 0, alphabet)
    mut out = u8_buf(length)
    let limit = rand_unbiased_limit63(al)
    mut i = 0
    while i < length {
        mut r = rng_next_u64(rng) & 9223372036854775807
        while r > limit {
            r = rng_next_u64(rng) & 9223372036854775807
        }
        out[i] = ab[r % al]
        i += 1
    }
    return str_from_u8(out, 0, length)
}

pub fn rand_alnum(mut rng: Xoshiro256pp, length: int) -> str {
    return rand_from_alphabet(rng, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789", length)
}
