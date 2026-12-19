// Standalone RFC 8439 ChaCha20 CSPRNG with buffered 64-byte keystream (Pure Rush, zero dependencies)
// Prefixed rc20_* internally to avoid colliding with packages/crypto symbols.

struct ChaCha20Rng {
    pub key: i64_buf,
    pub nonce: i64_buf,
    pub counter: int,
    pub buf: u8_buf,
    pub pos: int
}

fn rc20_block(key: i64_buf, nonce: i64_buf, counter: int, mut out: u8_buf) -> int {
    let s0 = 1634760805  // "expa"
    let s1 = 857760878   // "nd 3"
    let s2 = 2036477234  // "2-by"
    let s3 = 1797285236  // "te k"
    let s4 = key[0]; let s5 = key[1]; let s6 = key[2]; let s7 = key[3]
    let s8 = key[4]; let s9 = key[5]; let s10 = key[6]; let s11 = key[7]
    let s12 = counter & 4294967295
    let s13 = nonce[0]; let s14 = nonce[1]; let s15 = nonce[2]

    mut x0 = s0;  mut x1 = s1;  mut x2 = s2;  mut x3 = s3
    mut x4 = s4;  mut x5 = s5;  mut x6 = s6;  mut x7 = s7
    mut x8 = s8;  mut x9 = s9;  mut x10 = s10; mut x11 = s11
    mut x12 = s12; mut x13 = s13; mut x14 = s14; mut x15 = s15

    mut r = 0
    mut t = 0
    while r < 10 {
        // Column rounds
        x0 = (x0 + x4) & 4294967295; t = x12 ^ x0; x12 = (((t << 16) & 4294967295) + (t >> 16)) & 4294967295
        x8 = (x8 + x12) & 4294967295; t = x4 ^ x8; x4 = (((t << 12) & 4294967295) + (t >> 20)) & 4294967295
        x0 = (x0 + x4) & 4294967295; t = x12 ^ x0; x12 = (((t << 8) & 4294967295) + (t >> 24)) & 4294967295
        x8 = (x8 + x12) & 4294967295; t = x4 ^ x8; x4 = (((t << 7) & 4294967295) + (t >> 25)) & 4294967295

        x1 = (x1 + x5) & 4294967295; t = x13 ^ x1; x13 = (((t << 16) & 4294967295) + (t >> 16)) & 4294967295
        x9 = (x9 + x13) & 4294967295; t = x5 ^ x9; x5 = (((t << 12) & 4294967295) + (t >> 20)) & 4294967295
        x1 = (x1 + x5) & 4294967295; t = x13 ^ x1; x13 = (((t << 8) & 4294967295) + (t >> 24)) & 4294967295
        x9 = (x9 + x13) & 4294967295; t = x5 ^ x9; x5 = (((t << 7) & 4294967295) + (t >> 25)) & 4294967295

        x2 = (x2 + x6) & 4294967295; t = x14 ^ x2; x14 = (((t << 16) & 4294967295) + (t >> 16)) & 4294967295
        x10 = (x10 + x14) & 4294967295; t = x6 ^ x10; x6 = (((t << 12) & 4294967295) + (t >> 20)) & 4294967295
        x2 = (x2 + x6) & 4294967295; t = x14 ^ x2; x14 = (((t << 8) & 4294967295) + (t >> 24)) & 4294967295
        x10 = (x10 + x14) & 4294967295; t = x6 ^ x10; x6 = (((t << 7) & 4294967295) + (t >> 25)) & 4294967295

        x3 = (x3 + x7) & 4294967295; t = x15 ^ x3; x15 = (((t << 16) & 4294967295) + (t >> 16)) & 4294967295
        x11 = (x11 + x15) & 4294967295; t = x7 ^ x11; x7 = (((t << 12) & 4294967295) + (t >> 20)) & 4294967295
        x3 = (x3 + x7) & 4294967295; t = x15 ^ x3; x15 = (((t << 8) & 4294967295) + (t >> 24)) & 4294967295
        x11 = (x11 + x15) & 4294967295; t = x7 ^ x11; x7 = (((t << 7) & 4294967295) + (t >> 25)) & 4294967295

        // Diagonal rounds
        x0 = (x0 + x5) & 4294967295; t = x15 ^ x0; x15 = (((t << 16) & 4294967295) + (t >> 16)) & 4294967295
        x10 = (x10 + x15) & 4294967295; t = x5 ^ x10; x5 = (((t << 12) & 4294967295) + (t >> 20)) & 4294967295
        x0 = (x0 + x5) & 4294967295; t = x15 ^ x0; x15 = (((t << 8) & 4294967295) + (t >> 24)) & 4294967295
        x10 = (x10 + x15) & 4294967295; t = x5 ^ x10; x5 = (((t << 7) & 4294967295) + (t >> 25)) & 4294967295

        x1 = (x1 + x6) & 4294967295; t = x12 ^ x1; x12 = (((t << 16) & 4294967295) + (t >> 16)) & 4294967295
        x11 = (x11 + x12) & 4294967295; t = x6 ^ x11; x6 = (((t << 12) & 4294967295) + (t >> 20)) & 4294967295
        x1 = (x1 + x6) & 4294967295; t = x12 ^ x1; x12 = (((t << 8) & 4294967295) + (t >> 24)) & 4294967295
        x11 = (x11 + x12) & 4294967295; t = x6 ^ x11; x6 = (((t << 7) & 4294967295) + (t >> 25)) & 4294967295

        x2 = (x2 + x7) & 4294967295; t = x13 ^ x2; x13 = (((t << 16) & 4294967295) + (t >> 16)) & 4294967295
        x8 = (x8 + x13) & 4294967295; t = x7 ^ x8; x7 = (((t << 12) & 4294967295) + (t >> 20)) & 4294967295
        x2 = (x2 + x7) & 4294967295; t = x13 ^ x2; x13 = (((t << 8) & 4294967295) + (t >> 24)) & 4294967295
        x8 = (x8 + x13) & 4294967295; t = x7 ^ x8; x7 = (((t << 7) & 4294967295) + (t >> 25)) & 4294967295

        x3 = (x3 + x4) & 4294967295; t = x14 ^ x3; x14 = (((t << 16) & 4294967295) + (t >> 16)) & 4294967295
        x9 = (x9 + x14) & 4294967295; t = x4 ^ x9; x4 = (((t << 12) & 4294967295) + (t >> 20)) & 4294967295
        x3 = (x3 + x4) & 4294967295; t = x14 ^ x3; x14 = (((t << 8) & 4294967295) + (t >> 24)) & 4294967295
        x9 = (x9 + x14) & 4294967295; t = x4 ^ x9; x4 = (((t << 7) & 4294967295) + (t >> 25)) & 4294967295
        r += 1
    }

    rand_st_le_u32(out, 0, x0 + s0);   rand_st_le_u32(out, 4, x1 + s1)
    rand_st_le_u32(out, 8, x2 + s2);   rand_st_le_u32(out, 12, x3 + s3)
    rand_st_le_u32(out, 16, x4 + s4);  rand_st_le_u32(out, 20, x5 + s5)
    rand_st_le_u32(out, 24, x6 + s6);  rand_st_le_u32(out, 28, x7 + s7)
    rand_st_le_u32(out, 32, x8 + s8);  rand_st_le_u32(out, 36, x9 + s9)
    rand_st_le_u32(out, 40, x10 + s10); rand_st_le_u32(out, 44, x11 + s11)
    rand_st_le_u32(out, 48, x12 + s12); rand_st_le_u32(out, 52, x13 + s13)
    rand_st_le_u32(out, 56, x14 + s14); rand_st_le_u32(out, 60, x15 + s15)
    return 0
}

fn rc20_refill(mut rng: ChaCha20Rng) -> int {
    rc20_block(rng.key, rng.nonce, rng.counter, rng.buf)
    let next_c = (rng.counter + 1) & 4294967295
    rng.counter = next_c
    if next_c == 0 {
        // Advance 96-bit nonce on 32-bit counter wraparound to prevent keystream reuse.
        let n0 = (rng.nonce[0] + 1) & 4294967295
        rng.nonce[0] = n0
        if n0 == 0 {
            let n1 = (rng.nonce[1] + 1) & 4294967295
            rng.nonce[1] = n1
            if n1 == 0 { rng.nonce[2] = (rng.nonce[2] + 1) & 4294967295 }
        }
    }
    rng.pos = 0
    return 0
}

pub fn csprng_from_key_nonce(key32: u8_buf, nonce12: u8_buf, counter: int) -> ChaCha20Rng {
    mut key = i64_buf(8)
    mut i = 0
    while i < 8 {
        if i * 4 + 4 <= len(key32) {
            key[i] = rand_le_u32(key32, i * 4)
        }
        i += 1
    }
    mut nonce = i64_buf(3)
    i = 0
    while i < 3 {
        if i * 4 + 4 <= len(nonce12) {
            nonce[i] = rand_le_u32(nonce12, i * 4)
        }
        i += 1
    }
    mut buf = u8_buf(64)
    return ChaCha20Rng { key: key, nonce: nonce, counter: counter & 4294967295, buf: buf, pos: 64 }
}

pub fn csprng_from_seed(seed32: u8_buf) -> ChaCha20Rng {
    mut zero12 = u8_buf(12)
    return csprng_from_key_nonce(seed32, zero12, 0)
}

pub fn csprng_from_u64(seed: int) -> ChaCha20Rng {
    mut sm = splitmix64_new(seed)
    mut key32 = u8_buf(32)
    mut i = 0
    while i < 4 {
        rand_st_le_u64(key32, i * 8, splitmix64_next_u64(sm))
        i += 1
    }
    mut rng = csprng_from_seed(key32)
    buf_fill(key32, 0)
    return rng
}

pub fn csprng_fill_bytes(mut rng: ChaCha20Rng, mut dst: u8_buf, off: int, n: int) -> int {
    if n < 0 || off < 0 || off > len(dst) || n > len(dst) - off { return -22 }
    mut written = 0
    while written < n {
        if rng.pos >= 64 { rc20_refill(rng) }
        mut avail = 64 - rng.pos
        let need = n - written
        if avail > need { avail = need }
        buf_copy(dst, off + written, rng.buf, rng.pos, avail)
        mut wi = 0
        while wi < avail { rng.buf[rng.pos + wi] = 0; wi += 1 }
        rng.pos += avail
        written += avail
    }
    return n
}

// Mixes 32 bytes of fresh entropy into the existing key and forward-derived keystream.
pub fn csprng_reseed(mut rng: ChaCha20Rng, seed32: u8_buf) -> int {
    if len(seed32) < 32 { return -22 }
    mut derived = u8_buf(32)
    csprng_fill_bytes(rng, derived, 0, 32)
    mut i = 0
    while i < 8 {
        rng.key[i] = (rng.key[i] ^ rand_le_u32(derived, i * 4) ^ rand_le_u32(seed32, i * 4)) & 4294967295
        i += 1
    }
    buf_fill(derived, 0)
    buf_fill(rng.buf, 0)
    rng.counter = 0
    rng.pos = 64
    return 0
}

pub fn csprng_next_u32(mut rng: ChaCha20Rng) -> int {
    if rng.pos >= 64 {
        rc20_refill(rng)
    } else if rng.pos + 4 > 64 {
        mut acc = 0
        mut sh = 0
        while sh < 32 {
            if rng.pos >= 64 { rc20_refill(rng) }
            acc += (rng.buf[rng.pos] & 255) << sh
            rng.pos += 1
            sh += 8
        }
        return acc & 4294967295
    }
    let v = u8_le(rng.buf, rng.pos, 4) & 4294967295
    rng.pos += 4
    return v
}

pub fn csprng_next_u64(mut rng: ChaCha20Rng) -> int {
    if rng.pos >= 64 {
        rc20_refill(rng)
    } else if rng.pos + 8 > 64 {
        mut acc = 0
        mut sh = 0
        while sh < 64 {
            if rng.pos >= 64 { rc20_refill(rng) }
            acc += (rng.buf[rng.pos] & 255) << sh
            rng.pos += 1
            sh += 8
        }
        return acc
    }
    let v = u8_le(rng.buf, rng.pos, 8)
    rng.pos += 8
    return v
}

pub fn csprng_f64(mut rng: ChaCha20Rng) -> float {
    return rand_u64_to_f64_unit(csprng_next_u64(rng))
}

pub fn csprng_below(mut rng: ChaCha20Rng, bound: int) -> int {
    if bound <= 1 { return 0 }
    let limit = rand_unbiased_limit63(bound)
    while 1 == 1 {
        let r = csprng_next_u64(rng) & 9223372036854775807
        if r <= limit { return r % bound }
    }
    return 0
}

pub fn csprng_range(mut rng: ChaCha20Rng, lo: int, hi: int) -> int {
    if hi <= lo { return lo }
    let span = hi - lo
    if span > 0 { return lo + csprng_below(rng, span) }
    while 1 == 1 {
        let u = csprng_next_u64(rng)
        if u >= lo && u < hi { return u }
    }
    return lo
}

pub fn csprng_zeroize(mut rng: ChaCha20Rng) -> int {
    buf_fill(rng.key, 0)
    buf_fill(rng.nonce, 0)
    buf_fill(rng.buf, 0)
    rng.counter = 0
    rng.pos = 64
    return 0
}
