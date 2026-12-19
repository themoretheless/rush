// OS cryptographic entropy backed by io_random (Darwin arc4random_buf) (Pure Rush)

pub fn rand_os_bytes(mut dst: u8_buf, off: int, n: int) -> int {
    if n < 0 || off < 0 || off > len(dst) || n > len(dst) - off { return -22 }
    if n == 0 { return 0 }
    return io_random(dst, off, n)
}

pub fn rand_os_u64() -> int {
    mut b = u8_buf(8)
    let rc = io_random(b, 0, 8)
    assert(rc == 0, "CSPRNG io_random failed")
    let v = rand_le_u64(b, 0)
    buf_fill(b, 0)
    return v
}

pub fn rand_os_u32() -> int {
    mut b = u8_buf(4)
    let rc = io_random(b, 0, 4)
    assert(rc == 0, "CSPRNG io_random failed")
    let v = rand_le_u32(b, 0)
    buf_fill(b, 0)
    return v
}

// Strictly unbiased uniform integer in [0, bound) drawn from OS entropy.
pub fn rand_os_below(bound: int) -> int {
    if bound <= 1 { return 0 }
    let limit = rand_unbiased_limit63(bound)
    mut b = u8_buf(8)
    while 1 == 1 {
        let _rc = io_random(b, 0, 8)
        let r = u8_le(b, 0, 8) & 9223372036854775807
        if r <= limit {
            buf_fill(b, 0)
            return r % bound
        }
    }
    buf_fill(b, 0)
    return 0
}

pub fn rand_os_range(lo: int, hi: int) -> int {
    if hi <= lo { return lo }
    let span = hi - lo
    if span > 0 { return lo + rand_os_below(span) }
    mut b = u8_buf(8)
    while 1 == 1 {
        let _rc = io_random(b, 0, 8)
        let u = u8_le(b, 0, 8)
        if u >= lo && u < hi {
            buf_fill(b, 0)
            return u
        }
    }
    buf_fill(b, 0)
    return lo
}

pub fn rand_os_f64() -> float {
    return rand_u64_to_f64_unit(rand_os_u64())
}

pub fn rand_os_hex(n_bytes: int) -> str {
    if n_bytes <= 0 { return "" }
    mut b = u8_buf(n_bytes)
    let _rc = io_random(b, 0, n_bytes)
    let s = rand_bytes_to_hex(b, 0, n_bytes)
    buf_fill(b, 0)
    return s
}

fn _rand_b64url_ch(v: int) -> int {
    if v < 26 { return 65 + v }
    if v < 52 { return 71 + v }
    if v < 62 { return v - 4 }
    if v == 62 { return 45 }
    return 95
}

// Generates a URL-safe RFC 4648 base64url token (no padding) from n_bytes of OS entropy.
pub fn rand_os_token_urlsafe(n_bytes: int) -> str {
    if n_bytes <= 0 { return "" }
    mut src = u8_buf(n_bytes)
    let _rc = io_random(src, 0, n_bytes)
    let out_cap = ((n_bytes + 2) / 3) * 4 + 4
    mut out = u8_buf(out_cap)
    mut i = 0
    mut w = 0
    while i < n_bytes {
        let b0 = src[i] & 255
        let has1 = i + 1 < n_bytes
        let has2 = i + 2 < n_bytes
        mut b1 = 0
        mut b2 = 0
        if has1 { b1 = src[i + 1] & 255 }
        if has2 { b2 = src[i + 2] & 255 }
        let triple = (b0 << 16) + (b1 << 8) + b2
        out[w] = _rand_b64url_ch((triple >> 18) & 63); w += 1
        out[w] = _rand_b64url_ch((triple >> 12) & 63); w += 1
        if has1 { out[w] = _rand_b64url_ch((triple >> 6) & 63); w += 1 }
        if has2 { out[w] = _rand_b64url_ch(triple & 63); w += 1 }
        i += 3
    }
    buf_fill(src, 0)
    let res = str_from_u8(out, 0, w)
    buf_fill(out, 0)
    return res
}

pub fn rand_os_alnum(length: int) -> str {
    if length <= 0 { return "" }
    mut out = u8_buf(length)
    mut raw = u8_buf(length + 32)
    mut rpos = 0
    mut rlen = 0
    mut i = 0
    while i < length {
        if rpos >= rlen {
            let need = length - i + 16
            mut take = len(raw)
            if take > need { take = need }
            let _rc = io_random(raw, 0, take)
            rpos = 0
            rlen = take
        }
        let byte = raw[rpos] & 255
        rpos += 1
        if byte < 248 {
            let v = byte % 62
            if v < 26 { out[i] = 65 + v }
            else if v < 52 { out[i] = 71 + v }
            else { out[i] = v - 4 }
            i += 1
        }
    }
    buf_fill(raw, 0)
    let res = str_from_u8(out, 0, length)
    buf_fill(out, 0)
    return res
}

// Seeds a Xoshiro256++ instance from 32 bytes of OS entropy (guaranteed non-zero state).
pub fn rng_from_os() -> Xoshiro256pp {
    mut seed = u8_buf(32)
    while 1 == 1 {
        let _rc = io_random(seed, 0, 32)
        let s0 = rand_le_u64(seed, 0)
        let s1 = rand_le_u64(seed, 8)
        let s2 = rand_le_u64(seed, 16)
        let s3 = rand_le_u64(seed, 24)
        if s0 != 0 || s1 != 0 || s2 != 0 || s3 != 0 {
            buf_fill(seed, 0)
            return Xoshiro256pp { s0: s0, s1: s1, s2: s2, s3: s3 }
        }
    }
    return xoshiro_new(1)
}

// Seeds a standalone ChaCha20 CSPRNG from 44 bytes of OS entropy (32-byte key + 12-byte nonce).
pub fn csprng_from_os() -> ChaCha20Rng {
    mut key = u8_buf(32)
    mut nonce = u8_buf(12)
    let r1 = io_random(key, 0, 32)
    let r2 = io_random(nonce, 0, 12)
    assert(r1 == 0 && r2 == 0, "CSPRNG io_random failed")
    mut rng = csprng_from_key_nonce(key, nonce, 0)
    buf_fill(key, 0)
    buf_fill(nonce, 0)
    return rng
}
