// RFC 8439 ChaCha20, Poly1305, ChaCha20-Poly1305 & XChaCha20-Poly1305 (Pure Rush)

fn cc_ld32_le(b: u8_buf, off: int) -> int {
    return ((b[off] & 255) + ((b[off + 1] & 255) << 8) + ((b[off + 2] & 255) << 16) + ((b[off + 3] & 255) << 24)) & 4294967295
}

fn cc_st32_le(mut b: u8_buf, off: int, v: int) {
    let x = v & 4294967295
    b[off] = x & 255
    b[off + 1] = (x >> 8) & 255
    b[off + 2] = (x >> 16) & 255
    b[off + 3] = (x >> 24) & 255
    return 0
}

// 20-round ChaCha core kept in 16 scalar locals with inlined 32-bit rotations.
fn cc_rounds(mut w: i64_buf) {
    mut x0 = w[0];  mut x1 = w[1];  mut x2 = w[2];  mut x3 = w[3]
    mut x4 = w[4];  mut x5 = w[5];  mut x6 = w[6];  mut x7 = w[7]
    mut x8 = w[8];  mut x9 = w[9];  mut x10 = w[10]; mut x11 = w[11]
    mut x12 = w[12]; mut x13 = w[13]; mut x14 = w[14]; mut x15 = w[15]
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
    w[0] = x0;  w[1] = x1;  w[2] = x2;  w[3] = x3
    w[4] = x4;  w[5] = x5;  w[6] = x6;  w[7] = x7
    w[8] = x8;  w[9] = x9;  w[10] = x10; w[11] = x11
    w[12] = x12; w[13] = x13; w[14] = x14; w[15] = x15
    return 0
}

fn cc_init_state(mut st: i64_buf, key32: u8_buf, counter: int, nonce12: u8_buf) {
    st[0] = 1634760805 // "expa"
    st[1] = 857760878  // "nd 3"
    st[2] = 2036477234 // "2-by"
    st[3] = 1797285236 // "te k"
    mut i = 0
    while i < 8 {
        st[4 + i] = cc_ld32_le(key32, i * 4)
        i += 1
    }
    st[12] = counter & 4294967295
    st[13] = cc_ld32_le(nonce12, 0)
    st[14] = cc_ld32_le(nonce12, 4)
    st[15] = cc_ld32_le(nonce12, 8)
    return 0
}

// HChaCha20 (draft-irtf-cfrg-xchacha): 32-byte key + 16-byte nonce -> 32-byte subkey.
pub fn hchacha20(key32: u8_buf, nonce16: u8_buf, mut out32: u8_buf) -> int {
    if len(key32) < 32 || len(nonce16) < 16 || len(out32) < 32 { return -22 }
    mut w = i64_buf(16)
    w[0] = 1634760805
    w[1] = 857760878
    w[2] = 2036477234
    w[3] = 1797285236
    mut i = 0
    while i < 8 {
        w[4 + i] = cc_ld32_le(key32, i * 4)
        i += 1
    }
    w[12] = cc_ld32_le(nonce16, 0)
    w[13] = cc_ld32_le(nonce16, 4)
    w[14] = cc_ld32_le(nonce16, 8)
    w[15] = cc_ld32_le(nonce16, 12)
    cc_rounds(w)
    cc_st32_le(out32, 0, w[0])
    cc_st32_le(out32, 4, w[1])
    cc_st32_le(out32, 8, w[2])
    cc_st32_le(out32, 12, w[3])
    cc_st32_le(out32, 16, w[12])
    cc_st32_le(out32, 20, w[13])
    cc_st32_le(out32, 24, w[14])
    cc_st32_le(out32, 28, w[15])
    buf_fill(w, 0)
    return 0
}

// RFC 8439 §2.4 ChaCha20 XOR stream cipher.
pub fn chacha20_xor(
    key32: u8_buf, nonce12: u8_buf, counter: int,
    src: u8_buf, src_off: int, n: int,
    mut dst: u8_buf, dst_off: int
) -> int {
    if len(key32) < 32 || len(nonce12) < 12 { return -22 }
    if n < 0 || src_off < 0 || dst_off < 0 { return -22 }
    if src_off > len(src) || n > len(src) - src_off || dst_off > len(dst) || n > len(dst) - dst_off { return -22 }
    if n == 0 { return 0 }

    mut st = i64_buf(16)
    mut wk = i64_buf(16)
    mut ks = u8_buf(64)
    mut ctr = counter & 4294967295
    cc_init_state(st, key32, ctr, nonce12)
    mut pos = 0
    while pos < n {
        st[12] = ctr
        mut i = 0
        while i < 16 { wk[i] = st[i]; i += 1 }
        cc_rounds(wk)
        i = 0
        while i < 16 {
            cc_st32_le(ks, i * 4, (wk[i] + st[i]) & 4294967295)
            i += 1
        }
        mut take = n - pos
        if take > 64 { take = 64 }
        i = 0
        while i < take {
            dst[dst_off + pos + i] = (src[src_off + pos + i] & 255) ^ (ks[i] & 255)
            i += 1
        }
        pos += take
        ctr = (ctr + 1) & 4294967295
    }
    buf_fill(ks, 0)
    buf_fill(wk, 0)
    buf_fill(st, 0)
    return n
}

// Poly1305 state using 5 x 26-bit limbs (mod 2^130 - 5); r[5..9] stores precomputed 5 * r[1..5]
fn p1305_init_r(key32: u8_buf, mut r: i64_buf) {
    let c0 = cc_ld32_le(key32, 0) & 268435455  // 0x0fffffff
    let c1 = cc_ld32_le(key32, 4) & 268435452  // 0x0ffffffc
    let c2 = cc_ld32_le(key32, 8) & 268435452  // 0x0ffffffc
    let c3 = cc_ld32_le(key32, 12) & 268435452 // 0x0ffffffc
    r[0] = c0 & 67108863
    r[1] = ((c0 >> 26) + (c1 << 6)) & 67108863
    r[2] = ((c1 >> 20) + (c2 << 12)) & 67108863
    r[3] = ((c2 >> 14) + (c3 << 18)) & 67108863
    r[4] = (c3 >> 8) & 16777215
    r[5] = r[1] * 5
    r[6] = r[2] * 5
    r[7] = r[3] * 5
    r[8] = r[4] * 5
    return 0
}

fn p1305_block(mut h: i64_buf, r: i64_buf, b16: u8_buf, boff: int, hibit: int) {
    let t0 = cc_ld32_le(b16, boff)
    let t1 = cc_ld32_le(b16, boff + 4)
    let t2 = cc_ld32_le(b16, boff + 8)
    let t3 = cc_ld32_le(b16, boff + 12)

    let h0 = h[0] + (t0 & 67108863)
    let h1 = h[1] + (((t0 >> 26) + (t1 << 6)) & 67108863)
    let h2 = h[2] + (((t1 >> 20) + (t2 << 12)) & 67108863)
    let h3 = h[3] + (((t2 >> 14) + (t3 << 18)) & 67108863)
    let h4 = h[4] + ((t3 >> 8) & 16777215) + hibit

    let r0 = r[0]; let r1 = r[1]; let r2 = r[2]; let r3 = r[3]; let r4 = r[4]
    let s1 = r[5]; let s2 = r[6]; let s3 = r[7]; let s4 = r[8]

    // Products fit comfortably in signed 64-bit (each term <= 2^27 * 2^26 * 5 < 2^56; sum < 2^59)
    mut d0 = h0 * r0 + h1 * s4 + h2 * s3 + h3 * s2 + h4 * s1
    mut d1 = h0 * r1 + h1 * r0 + h2 * s4 + h3 * s3 + h4 * s2
    mut d2 = h0 * r2 + h1 * r1 + h2 * r0 + h3 * s4 + h4 * s3
    mut d3 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + h4 * s4
    mut d4 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0

    mut c = d0 >> 26; d0 = d0 & 67108863; d1 += c
    c = d1 >> 26; d1 = d1 & 67108863; d2 += c
    c = d2 >> 26; d2 = d2 & 67108863; d3 += c
    c = d3 >> 26; d3 = d3 & 67108863; d4 += c
    c = d4 >> 26; d4 = d4 & 67108863; d0 += c * 5
    c = d0 >> 26; d0 = d0 & 67108863; d1 += c

    h[0] = d0; h[1] = d1; h[2] = d2; h[3] = d3; h[4] = d4
    return 0
}

fn p1305_finish(mut h: i64_buf, key32: u8_buf, mut tag16: u8_buf, tag_off: int) {
    mut h0 = h[0]; mut h1 = h[1]; mut h2 = h[2]; mut h3 = h[3]; mut h4 = h[4]
    mut c = h1 >> 26; h1 = h1 & 67108863; h2 += c
    c = h2 >> 26; h2 = h2 & 67108863; h3 += c
    c = h3 >> 26; h3 = h3 & 67108863; h4 += c
    c = h4 >> 26; h4 = h4 & 67108863; h0 += c * 5
    c = h0 >> 26; h0 = h0 & 67108863; h1 += c

    // Compute g = h - p = h + 5 - 2^130
    mut g0 = h0 + 5; c = g0 >> 26; g0 = g0 & 67108863
    mut g1 = h1 + c; c = g1 >> 26; g1 = g1 & 67108863
    mut g2 = h2 + c; c = g2 >> 26; g2 = g2 & 67108863
    mut g3 = h3 + c; c = g3 >> 26; g3 = g3 & 67108863
    let g4 = h4 + c - 67108864

    // Select g if g4 >= 0 (i.e., h >= p), else h (branchless constant-time mask)
    let mask = (g4 >> 63) & 67108863 // 0 if h>=p, 0x3ffffff if h<p
    let nmask = mask ^ 67108863
    h0 = (h0 & mask) + (g0 & nmask)
    h1 = (h1 & mask) + (g1 & nmask)
    h2 = (h2 & mask) + (g2 & nmask)
    h3 = (h3 & mask) + (g3 & nmask)
    h4 = (h4 & mask) + ((g4 & 67108863) & nmask)

    // Convert 5x26-bit -> 4x32-bit mod 2^128
    mut w0 = (h0 + (h1 << 26)) & 4294967295
    mut w1 = ((h1 >> 6) + (h2 << 20)) & 4294967295
    mut w2 = ((h2 >> 12) + (h3 << 14)) & 4294967295
    mut w3 = ((h3 >> 18) + (h4 << 8)) & 4294967295

    // Add s = key[16..32] mod 2^128
    let f0 = w0 + cc_ld32_le(key32, 16)
    let f1 = w1 + cc_ld32_le(key32, 20) + ((f0 >> 32) & 1)
    let f2 = w2 + cc_ld32_le(key32, 24) + ((f1 >> 32) & 1)
    let f3 = w3 + cc_ld32_le(key32, 28) + ((f2 >> 32) & 1)

    cc_st32_le(tag16, tag_off, f0 & 4294967295)
    cc_st32_le(tag16, tag_off + 4, f1 & 4294967295)
    cc_st32_le(tag16, tag_off + 8, f2 & 4294967295)
    cc_st32_le(tag16, tag_off + 12, f3 & 4294967295)
    return 0
}

// RFC 8439 §2.5 Poly1305 one-time authenticator.
pub fn poly1305_mac(
    key32: u8_buf,
    msg: u8_buf, off: int, n: int,
    mut tag16: u8_buf, tag_off: int
) -> int {
    if len(key32) < 32 || n < 0 || off < 0 || off + n > len(msg) || tag_off < 0 || tag_off + 16 > len(tag16) {
        return -22
    }
    mut r = i64_buf(9)
    mut h = i64_buf(5)
    p1305_init_r(key32, r)
    mut pos = 0
    while pos + 16 <= n {
        p1305_block(h, r, msg, off + pos, 16777216) // 2^24
        pos += 16
    }
    if pos < n {
        mut tail = u8_buf(16)
        let rem = n - pos
        buf_copy(tail, 0, msg, off + pos, rem)
        tail[rem] = 1
        p1305_block(h, r, tail, 0, 0)
        buf_fill(tail, 0)
    }
    p1305_finish(h, key32, tag16, tag_off)
    return 16
}

fn cc_poly_key(key32: u8_buf, nonce12: u8_buf, mut otk32: u8_buf) {
    mut zeros = u8_buf(32)
    chacha20_xor(key32, nonce12, 0, zeros, 0, 32, otk32, 0)
    return 0
}

fn cc_st64_le(mut b: u8_buf, off: int, v: int) {
    let lo = v & 4294967295
    let hi = (v >> 32) & 4294967295
    cc_st32_le(b, off, lo)
    cc_st32_le(b, off + 4, hi)
    return 0
}

fn cc_aead_tag(
    key32: u8_buf, nonce12: u8_buf,
    aad: u8_buf, aad_len: int,
    ct: u8_buf, ct_off: int, ct_len: int,
    mut tag16: u8_buf
) {
    let aad_off = 0
    mut otk = u8_buf(32)
    cc_poly_key(key32, nonce12, otk)
    mut r = i64_buf(9)
    mut h = i64_buf(5)
    p1305_init_r(otk, r)

    // Feed AAD padded to 16 bytes
    mut pos = 0
    mut blk = u8_buf(16)
    while pos + 16 <= aad_len {
        p1305_block(h, r, aad, aad_off + pos, 16777216)
        pos += 16
    }
    if pos < aad_len {
        buf_fill(blk, 0)
        buf_copy(blk, 0, aad, aad_off + pos, aad_len - pos)
        p1305_block(h, r, blk, 0, 16777216)
    }

    // Feed ciphertext padded to 16 bytes
    pos = 0
    while pos + 16 <= ct_len {
        p1305_block(h, r, ct, ct_off + pos, 16777216)
        pos += 16
    }
    if pos < ct_len {
        buf_fill(blk, 0)
        buf_copy(blk, 0, ct, ct_off + pos, ct_len - pos)
        p1305_block(h, r, blk, 0, 16777216)
    }

    // Feed 64-bit LE lengths
    buf_fill(blk, 0)
    cc_st64_le(blk, 0, aad_len)
    cc_st64_le(blk, 8, ct_len)
    p1305_block(h, r, blk, 0, 16777216)
    p1305_finish(h, otk, tag16, 0)
    buf_fill(otk, 0)
    buf_fill(blk, 0)
    buf_fill(h, 0)
    buf_fill(r, 0)
    return 0
}

// RFC 8439 §2.8 AEAD_CHACHA20_POLY1305 seal: writes ciphertext + 16-byte tag.
// Returns pt_len + 16 on success, or negative error code.
pub fn chacha20_poly1305_seal(
    key32: u8_buf, nonce12: u8_buf,
    aad: u8_buf, aad_len: int,
    pt: u8_buf, pt_off: int, pt_len: int,
    mut out: u8_buf
) -> int {
    let aad_off = 0
    let out_off = 0
    if len(key32) < 32 || len(nonce12) < 12 { return -22 }
    if aad_len < 0 || aad_off < 0 || aad_off > len(aad) || aad_len > len(aad) - aad_off { return -22 }
    if pt_len < 0 || pt_off < 0 || pt_off > len(pt) || pt_len > len(pt) - pt_off { return -22 }
    if out_off < 0 || len(out) - out_off < 16 || pt_len > len(out) - out_off - 16 { return -22 }
    if pt_len > 0 {
        let rc = chacha20_xor(key32, nonce12, 1, pt, pt_off, pt_len, out, out_off)
        if rc != pt_len { return rc }
    }
    mut tag16 = u8_buf(16)
    cc_aead_tag(key32, nonce12, aad, aad_len, out, out_off, pt_len, tag16)
    buf_copy(out, out_off + pt_len, tag16, 0, 16)
    buf_fill(tag16, 0)
    return pt_len + 16
}

// RFC 8439 §2.8 AEAD_CHACHA20_POLY1305 open: verifies tag in constant time.
// Returns plaintext length on success, -5 on authentication failure (zeroizing out), or -22 on bad bounds.
pub fn chacha20_poly1305_open(
    key32: u8_buf, nonce12: u8_buf,
    aad: u8_buf, aad_len: int,
    ct: u8_buf, ct_off: int, ct_len: int,
    mut out: u8_buf
) -> int {
    let aad_off = 0
    let out_off = 0
    if len(key32) < 32 || len(nonce12) < 12 { return -22 }
    if aad_len < 0 || aad_off < 0 || aad_off > len(aad) || aad_len > len(aad) - aad_off { return -22 }
    if ct_len < 16 || ct_off < 0 || ct_off > len(ct) || ct_len > len(ct) - ct_off { return -22 }
    let pt_len = ct_len - 16
    if out_off < 0 || out_off > len(out) || pt_len > len(out) - out_off { return -22 }
    mut want = u8_buf(16)
    cc_aead_tag(key32, nonce12, aad, aad_len, ct, ct_off, pt_len, want)
    let ok = ct_eq_buf(want, 0, ct, ct_off + pt_len, 16)
    buf_fill(want, 0)
    if ok == 0 {
        mut zi = 0
        while zi < pt_len { out[out_off + zi] = 0; zi += 1 }
        return -5
    }
    if pt_len > 0 {
        let rc = chacha20_xor(key32, nonce12, 1, ct, ct_off, pt_len, out, out_off)
        if rc != pt_len { return rc }
    }
    return pt_len
}

// XChaCha20-Poly1305 (24-byte nonce) seal.
pub fn xchacha20_poly1305_seal(
    key32: u8_buf, nonce24: u8_buf,
    aad: u8_buf, aad_len: int,
    pt: u8_buf, pt_off: int, pt_len: int,
    mut out: u8_buf
) -> int {
    if len(key32) < 32 || len(nonce24) < 24 { return -22 }
    mut subk = u8_buf(32)
    mut n12 = u8_buf(12)
    hchacha20(key32, nonce24, subk)
    buf_copy(n12, 4, nonce24, 16, 8)
    let rc = chacha20_poly1305_seal(subk, n12, aad, aad_len, pt, pt_off, pt_len, out)
    buf_fill(subk, 0)
    buf_fill(n12, 0)
    return rc
}

// XChaCha20-Poly1305 (24-byte nonce) open.
pub fn xchacha20_poly1305_open(
    key32: u8_buf, nonce24: u8_buf,
    aad: u8_buf, aad_len: int,
    ct: u8_buf, ct_off: int, ct_len: int,
    mut out: u8_buf
) -> int {
    if len(key32) < 32 || len(nonce24) < 24 { return -22 }
    mut subk = u8_buf(32)
    mut n12 = u8_buf(12)
    hchacha20(key32, nonce24, subk)
    buf_copy(n12, 4, nonce24, 16, 8)
    let rc = chacha20_poly1305_open(subk, n12, aad, aad_len, ct, ct_off, ct_len, out)
    buf_fill(subk, 0)
    buf_fill(n12, 0)
    return rc
}
