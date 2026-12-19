// GOST R 34.12-2015 "Kuznyechik" (RFC 7801) & "Magma" (RFC 8891)
// GOST R 34.13-2015 Modes (CTR, CBC/PKCS#7, OMAC/CMAC) & MGM AEAD (RFC 9058)
// Pure Rush, zero external dependencies. Reuses streebog_init_pi() from gost_streebog.r.

fn kuz_init_inv_pi(pi: u8_buf) -> u8_buf {
    mut inv = u8_buf(256)
    mut i = 0
    while i < 256 {
        inv[pi[i] & 255] = i
        i += 1
    }
    return inv
}

fn kuz_init_l_coeff() -> u8_buf {
    mut lc = u8_buf(16)
    lc[0] = 148; lc[1] = 32;  lc[2] = 133; lc[3] = 16
    lc[4] = 194; lc[5] = 192; lc[6] = 1;   lc[7] = 251
    lc[8] = 1;   lc[9] = 192; lc[10] = 194; lc[11] = 16
    lc[12] = 133; lc[13] = 32; lc[14] = 148; lc[15] = 1
    return lc
}

fn kuz_gf_mul(a: int, b: int) -> int {
    mut x = a & 255
    mut y = b & 255
    mut p = 0
    mut i = 0
    while i < 8 {
        let m = 0 - (y & 1)
        p = p ^ (x & m)
        let hi = 0 - ((x >> 7) & 1)
        x = ((x << 1) & 255) ^ (195 & hi)
        y = (y >> 1) & 255
        i += 1
    }
    return p & 255
}

fn kuz_l_apply(lc: u8_buf, mut s: u8_buf) -> int {
    mut r = 0
    while r < 16 {
        mut a0 = 0
        mut i = 0
        while i < 16 {
            a0 = a0 ^ kuz_gf_mul(s[i] & 255, lc[i] & 255)
            i += 1
        }
        i = 15
        while i >= 1 {
            s[i] = s[i - 1] & 255
            i -= 1
        }
        s[0] = a0 & 255
        r += 1
    }
    return 0
}

fn kuz_l_inv_apply(lc: u8_buf, mut s: u8_buf) -> int {
    mut r = 0
    while r < 16 {
        let a0 = s[0] & 255
        mut i = 0
        while i < 15 {
            s[i] = s[i + 1] & 255
            i += 1
        }
        s[15] = a0
        mut x = 0
        i = 0
        while i < 16 {
            x = x ^ kuz_gf_mul(s[i] & 255, lc[i] & 255)
            i += 1
        }
        s[15] = x & 255
        r += 1
    }
    return 0
}

fn kuz_expand_key(key32: u8_buf, pi: u8_buf, lc: u8_buf, mut rk: u8_buf) -> int {
    mut k1 = u8_buf(16)
    mut k2 = u8_buf(16)
    mut t = u8_buf(16)
    mut ci = u8_buf(16)
    buf_copy(k1, 0, key32, 0, 16)
    buf_copy(k2, 0, key32, 16, 16)
    buf_copy(rk, 0, k1, 0, 16)
    buf_copy(rk, 16, k2, 0, 16)

    mut j = 0
    while j < 4 {
        mut i = 0
        while i < 8 {
            buf_fill(ci, 0)
            ci[15] = j * 8 + i + 1
            kuz_l_apply(lc, ci)
            mut m = 0
            while m < 16 {
                t[m] = pi[(k1[m] & 255) ^ (ci[m] & 255)] & 255
                m += 1
            }
            kuz_l_apply(lc, t)
            m = 0
            while m < 16 {
                let next_k1 = (t[m] & 255) ^ (k2[m] & 255)
                k2[m] = k1[m] & 255
                k1[m] = next_k1
                m += 1
            }
            i += 1
        }
        let off = (j + 1) * 32
        buf_copy(rk, off, k1, 0, 16)
        buf_copy(rk, off + 16, k2, 0, 16)
        j += 1
    }
    buf_fill(k1, 0); buf_fill(k2, 0); buf_fill(t, 0); buf_fill(ci, 0)
    return 0
}

fn kuz_enc_with_rk(rk: u8_buf, pi: u8_buf, lc: u8_buf, in16: u8_buf, in_off: int, mut out16: u8_buf) -> int {
    mut s = u8_buf(16)
    mut i = 0
    while i < 16 { s[i] = in16[in_off + i] & 255; i += 1 }
    mut r = 0
    while r < 9 {
        let ro = r * 16
        i = 0
        while i < 16 {
            s[i] = pi[(s[i] & 255) ^ (rk[ro + i] & 255)] & 255
            i += 1
        }
        kuz_l_apply(lc, s)
        r += 1
    }
    i = 0
    while i < 16 {
        out16[i] = (s[i] & 255) ^ (rk[144 + i] & 255)
        i += 1
    }
    buf_fill(s, 0)
    return 0
}

fn kuz_dec_with_rk(rk: u8_buf, inv_pi: u8_buf, lc: u8_buf, in16: u8_buf, in_off: int, mut out16: u8_buf) -> int {
    mut s = u8_buf(16)
    mut i = 0
    while i < 16 {
        s[i] = (in16[in_off + i] & 255) ^ (rk[144 + i] & 255)
        i += 1
    }
    mut r = 8
    while r >= 0 {
        kuz_l_inv_apply(lc, s)
        let ro = r * 16
        i = 0
        while i < 16 {
            s[i] = (inv_pi[s[i] & 255] & 255) ^ (rk[ro + i] & 255)
            i += 1
        }
        r -= 1
    }
    buf_copy(out16, 0, s, 0, 16)
    buf_fill(s, 0)
    return 0
}

// RFC 7801 Kuznyechik single-block encryption (256-bit key, 128-bit block).
pub fn kuznyechik_encrypt_block(key32: u8_buf, in16: u8_buf, in_off: int, mut out16: u8_buf, out_off: int) -> int {
    if len(key32) < 32 || in_off < 0 || in_off + 16 > len(in16) || out_off < 0 || out_off + 16 > len(out16) {
        return -22
    }
    let pi = streebog_init_pi()
    let lc = kuz_init_l_coeff()
    mut rk = u8_buf(160)
    mut tmp = u8_buf(16)
    kuz_expand_key(key32, pi, lc, rk)
    kuz_enc_with_rk(rk, pi, lc, in16, in_off, tmp)
    buf_copy(out16, out_off, tmp, 0, 16)
    buf_fill(rk, 0); buf_fill(tmp, 0)
    return 16
}

// RFC 7801 Kuznyechik single-block decryption.
pub fn kuznyechik_decrypt_block(key32: u8_buf, in16: u8_buf, in_off: int, mut out16: u8_buf, out_off: int) -> int {
    if len(key32) < 32 || in_off < 0 || in_off + 16 > len(in16) || out_off < 0 || out_off + 16 > len(out16) {
        return -22
    }
    let pi = streebog_init_pi()
    let inv_pi = kuz_init_inv_pi(pi)
    let lc = kuz_init_l_coeff()
    mut rk = u8_buf(160)
    mut tmp = u8_buf(16)
    kuz_expand_key(key32, pi, lc, rk)
    kuz_dec_with_rk(rk, inv_pi, lc, in16, in_off, tmp)
    buf_copy(out16, out_off, tmp, 0, 16)
    buf_fill(rk, 0); buf_fill(tmp, 0)
    return 16
}

// ---------------- Magma (GOST R 34.12-2015, RFC 8891, id-tc26-gost-28147-param-Z) ----------------

fn magma_init_pi() -> u8_buf {
    mut p = u8_buf(128)
    // Pi_0
    p[0] = 12; p[1] = 4;  p[2] = 6;  p[3] = 2;  p[4] = 10; p[5] = 5;  p[6] = 11; p[7] = 9
    p[8] = 14; p[9] = 8;  p[10] = 13; p[11] = 7; p[12] = 0; p[13] = 3; p[14] = 15; p[15] = 1
    // Pi_1
    p[16] = 6; p[17] = 8;  p[18] = 2; p[19] = 3;  p[20] = 9; p[21] = 10; p[22] = 5; p[23] = 12
    p[24] = 1; p[25] = 14; p[26] = 4; p[27] = 7;  p[28] = 11; p[29] = 13; p[30] = 0; p[31] = 15
    // Pi_2
    p[32] = 11; p[33] = 3; p[34] = 5;  p[35] = 8;  p[36] = 2; p[37] = 15; p[38] = 10; p[39] = 13
    p[40] = 14; p[41] = 1; p[42] = 7;  p[43] = 4;  p[44] = 12; p[45] = 9; p[46] = 6;  p[47] = 0
    // Pi_3
    p[48] = 12; p[49] = 8; p[50] = 2;  p[51] = 1;  p[52] = 13; p[53] = 4; p[54] = 15; p[55] = 6
    p[56] = 7;  p[57] = 0; p[58] = 10; p[59] = 5;  p[60] = 3;  p[61] = 14; p[62] = 9; p[63] = 11
    // Pi_4
    p[64] = 7; p[65] = 15; p[66] = 5; p[67] = 10; p[68] = 8;  p[69] = 1; p[70] = 6;  p[71] = 13
    p[72] = 0; p[73] = 9;  p[74] = 3; p[75] = 14; p[76] = 11; p[77] = 4; p[78] = 2;  p[79] = 12
    // Pi_5
    p[80] = 5;  p[81] = 13; p[82] = 15; p[83] = 6; p[84] = 9; p[85] = 2; p[86] = 12; p[87] = 10
    p[88] = 11; p[89] = 7;  p[90] = 8;  p[91] = 1; p[92] = 4; p[93] = 3; p[94] = 14; p[95] = 0
    // Pi_6
    p[96] = 8;  p[97] = 14; p[98] = 2;  p[99] = 5;  p[100] = 6;  p[101] = 9;  p[102] = 1; p[103] = 12
    p[104] = 15; p[105] = 4; p[106] = 11; p[107] = 0; p[108] = 13; p[109] = 10; p[110] = 3; p[111] = 7
    // Pi_7
    p[112] = 1; p[113] = 7;  p[114] = 14; p[115] = 13; p[116] = 0; p[117] = 5;  p[118] = 8;  p[119] = 3
    p[120] = 4; p[121] = 15; p[122] = 10; p[123] = 6;  p[124] = 9; p[125] = 12; p[126] = 11; p[127] = 2
    return p
}

fn magma_g(pi: u8_buf, k: int, a: int) -> int {
    let s = (k + a) & 4294967295
    mut r = 0
    mut i = 0
    while i < 8 {
        let nib = (s >> (i * 4)) & 15
        r = r + ((pi[i * 16 + nib] & 15) << (i * 4))
        i += 1
    }
    r = r & 4294967295
    return (((r << 11) & 4294967295) + ((r >> 21) & 2047)) & 4294967295
}

fn magma_ld32_be(b: u8_buf, off: int) -> int {
    return (((b[off] & 255) << 24) + ((b[off + 1] & 255) << 16) + ((b[off + 2] & 255) << 8) + (b[off + 3] & 255)) & 4294967295
}

fn magma_st32_be(mut b: u8_buf, off: int, v: int) -> int {
    let x = v & 4294967295
    b[off] = (x >> 24) & 255
    b[off + 1] = (x >> 16) & 255
    b[off + 2] = (x >> 8) & 255
    b[off + 3] = x & 255
    return 0
}

fn magma_expand_key(key32: u8_buf, mut rk: i64_buf) -> int {
    mut i = 0
    while i < 8 {
        let kw = magma_ld32_be(key32, i * 4)
        rk[i] = kw
        rk[8 + i] = kw
        rk[16 + i] = kw
        rk[31 - i] = kw
        i += 1
    }
    return 0
}

fn magma_run(rk: i64_buf, pi: u8_buf, in8: u8_buf, in_off: int, mut out8: u8_buf, dec: int) -> int {
    mut a1 = magma_ld32_be(in8, in_off)
    mut a0 = magma_ld32_be(in8, in_off + 4)
    mut i = 0
    while i < 31 {
        mut ki = i
        if dec != 0 { ki = 31 - i }
        let next_a0 = (magma_g(pi, rk[ki], a0) ^ a1) & 4294967295
        a1 = a0
        a0 = next_a0
        i += 1
    }
    mut kl = 31
    if dec != 0 { kl = 0 }
    a1 = (magma_g(pi, rk[kl], a0) ^ a1) & 4294967295
    magma_st32_be(out8, 0, a1)
    magma_st32_be(out8, 4, a0)
    return 0
}

// RFC 8891 Magma single-block encryption (256-bit key, 64-bit block).
pub fn magma_encrypt_block(key32: u8_buf, in8: u8_buf, in_off: int, mut out8: u8_buf, out_off: int) -> int {
    if len(key32) < 32 || in_off < 0 || in_off + 8 > len(in8) || out_off < 0 || out_off + 8 > len(out8) {
        return -22
    }
    let pi = magma_init_pi()
    mut rk = i64_buf(32)
    mut tmp = u8_buf(8)
    magma_expand_key(key32, rk)
    magma_run(rk, pi, in8, in_off, tmp, 0)
    buf_copy(out8, out_off, tmp, 0, 8)
    buf_fill(tmp, 0)
    mut zi = 0; while zi < 32 { rk[zi] = 0; zi += 1 }
    return 8
}

// RFC 8891 Magma single-block decryption.
pub fn magma_decrypt_block(key32: u8_buf, in8: u8_buf, in_off: int, mut out8: u8_buf, out_off: int) -> int {
    if len(key32) < 32 || in_off < 0 || in_off + 8 > len(in8) || out_off < 0 || out_off + 8 > len(out8) {
        return -22
    }
    let pi = magma_init_pi()
    mut rk = i64_buf(32)
    mut tmp = u8_buf(8)
    magma_expand_key(key32, rk)
    magma_run(rk, pi, in8, in_off, tmp, 1)
    buf_copy(out8, out_off, tmp, 0, 8)
    buf_fill(tmp, 0)
    mut zi = 0; while zi < 32 { rk[zi] = 0; zi += 1 }
    return 8
}

// ---------------- GOST R 34.13-2015 Modes ----------------

fn gost_inc_be_range(mut blk: u8_buf, start: int, end_idx: int) -> int {
    mut i = end_idx
    while i >= start {
        let v = (blk[i] & 255) + 1
        blk[i] = v & 255
        if v < 256 { return 0 }
        i -= 1
    }
    return 0
}

// GOST R 34.13-2015 Kuznyechik-CTR (64-bit IV || 64-bit BE counter starting at 0).
pub fn kuznyechik_ctr(key32: u8_buf, iv8: u8_buf, src: u8_buf, n: int, mut out: u8_buf) -> int {
    if len(key32) < 32 || len(iv8) < 8 || n < 0 || n > len(src) || n > len(out) { return -22 }
    if n == 0 { return 0 }
    let pi = streebog_init_pi()
    let lc = kuz_init_l_coeff()
    mut rk = u8_buf(160)
    mut ctr = u8_buf(16)
    mut ks = u8_buf(16)
    kuz_expand_key(key32, pi, lc, rk)
    buf_copy(ctr, 0, iv8, 0, 8)

    mut pos = 0
    while pos < n {
        kuz_enc_with_rk(rk, pi, lc, ctr, 0, ks)
        mut take = n - pos
        if take > 16 { take = 16 }
        mut i = 0
        while i < take {
            out[pos + i] = (src[pos + i] & 255) ^ (ks[i] & 255)
            i += 1
        }
        gost_inc_be_range(ctr, 8, 15)
        pos += take
    }
    buf_fill(rk, 0); buf_fill(ctr, 0); buf_fill(ks, 0)
    return n
}

// GOST R 34.13-2015 Kuznyechik-CBC encrypt with PKCS#7 padding.
pub fn kuznyechik_cbc_encrypt(key32: u8_buf, iv16: u8_buf, pt: u8_buf, pt_len: int, mut out: u8_buf) -> int {
    if len(key32) < 32 || len(iv16) < 16 || pt_len < 0 || pt_len > len(pt) { return -22 }
    let pad = 16 - (pt_len % 16)
    let total = pt_len + pad
    if total > len(out) { return -22 }
    let pi = streebog_init_pi()
    let lc = kuz_init_l_coeff()
    mut rk = u8_buf(160)
    mut prev = u8_buf(16)
    mut blk = u8_buf(16)
    mut ct_blk = u8_buf(16)
    kuz_expand_key(key32, pi, lc, rk)
    buf_copy(prev, 0, iv16, 0, 16)

    mut pos = 0
    while pos < total {
        mut i = 0
        while i < 16 {
            mut b = pad
            if pos + i < pt_len { b = pt[pos + i] & 255 }
            blk[i] = b ^ (prev[i] & 255)
            i += 1
        }
        kuz_enc_with_rk(rk, pi, lc, blk, 0, ct_blk)
        buf_copy(out, pos, ct_blk, 0, 16)
        buf_copy(prev, 0, ct_blk, 0, 16)
        pos += 16
    }
    buf_fill(rk, 0); buf_fill(prev, 0); buf_fill(blk, 0); buf_fill(ct_blk, 0)
    return total
}

// GOST R 34.13-2015 Kuznyechik-CBC decrypt with constant-time PKCS#7 unpadding.
pub fn kuznyechik_cbc_decrypt(key32: u8_buf, iv16: u8_buf, ct: u8_buf, ct_len: int, mut out: u8_buf) -> int {
    if len(key32) < 32 || len(iv16) < 16 || ct_len <= 0 || ct_len > len(ct) || (ct_len % 16) != 0 { return -22 }
    if ct_len > len(out) { return -22 }
    let pi = streebog_init_pi()
    let inv_pi = kuz_init_inv_pi(pi)
    let lc = kuz_init_l_coeff()
    mut rk = u8_buf(160)
    mut prev = u8_buf(16)
    mut dec = u8_buf(16)
    kuz_expand_key(key32, pi, lc, rk)
    buf_copy(prev, 0, iv16, 0, 16)

    mut pos = 0
    while pos < ct_len {
        kuz_dec_with_rk(rk, inv_pi, lc, ct, pos, dec)
        mut i = 0
        while i < 16 {
            out[pos + i] = (dec[i] & 255) ^ (prev[i] & 255)
            i += 1
        }
        buf_copy(prev, 0, ct, pos, 16)
        pos += 16
    }
    buf_fill(rk, 0); buf_fill(prev, 0); buf_fill(dec, 0)
    return pkcs7_unpad_ct(out, ct_len)
}

fn omac_dbl(src: u8_buf, n: int, rb: int, mut dst: u8_buf) -> int {
    let msb = (src[0] >> 7) & 1
    mut i = 0
    while i < n - 1 {
        dst[i] = (((src[i] & 255) << 1) + ((src[i + 1] >> 7) & 1)) & 255
        i += 1
    }
    dst[n - 1] = (((src[n - 1] & 255) << 1) & 255) ^ ((rb & 255) & (0 - msb))
    return 0
}

// GOST R 34.13-2015 Kuznyechik-OMAC (CMAC, Rb = 0x87 = 135), writes 16-byte MAC to out16.
pub fn kuznyechik_omac(key32: u8_buf, msg: u8_buf, n: int, mut out16: u8_buf) -> int {
    if len(key32) < 32 || n < 0 || n > len(msg) || len(out16) < 16 { return -22 }
    let pi = streebog_init_pi()
    let lc = kuz_init_l_coeff()
    mut rk = u8_buf(160)
    mut zero = u8_buf(16)
    mut rblk = u8_buf(16)
    mut k1 = u8_buf(16)
    mut k2 = u8_buf(16)
    mut st = u8_buf(16)
    mut blk = u8_buf(16)
    kuz_expand_key(key32, pi, lc, rk)
    kuz_enc_with_rk(rk, pi, lc, zero, 0, rblk)
    omac_dbl(rblk, 16, 135, k1)
    omac_dbl(k1, 16, 135, k2)

    if n == 0 {
        blk[0] = 128
        mut i = 0
        while i < 16 { blk[i] = (blk[i] & 255) ^ (k2[i] & 255); i += 1 }
        kuz_enc_with_rk(rk, pi, lc, blk, 0, out16)
        buf_fill(rk, 0); buf_fill(rblk, 0); buf_fill(blk, 0); buf_fill(k1, 0); buf_fill(k2, 0)
        return 16
    }

    let nblocks = (n + 15) / 16
    mut bi = 0
    while bi < nblocks - 1 {
        let off = bi * 16
        mut i = 0
        while i < 16 { blk[i] = (st[i] & 255) ^ (msg[off + i] & 255); i += 1 }
        kuz_enc_with_rk(rk, pi, lc, blk, 0, st)
        bi += 1
    }
    let last_off = (nblocks - 1) * 16
    let rem = n - last_off
    buf_fill(blk, 0)
    buf_copy(blk, 0, msg, last_off, rem)
    if rem == 16 {
        mut i = 0
        while i < 16 { blk[i] = (st[i] & 255) ^ (blk[i] & 255) ^ (k1[i] & 255); i += 1 }
    } else {
        blk[rem] = 128
        mut i = 0
        while i < 16 { blk[i] = (st[i] & 255) ^ (blk[i] & 255) ^ (k2[i] & 255); i += 1 }
    }
    kuz_enc_with_rk(rk, pi, lc, blk, 0, out16)
    buf_fill(rk, 0); buf_fill(rblk, 0); buf_fill(k1, 0); buf_fill(k2, 0); buf_fill(st, 0); buf_fill(blk, 0)
    return 16
}

// GOST R 34.13-2015 Magma-CTR (32-bit IV || 32-bit BE counter starting at 0).
pub fn magma_ctr(key32: u8_buf, iv4: u8_buf, src: u8_buf, n: int, mut out: u8_buf) -> int {
    if len(key32) < 32 || len(iv4) < 4 || n < 0 || n > len(src) || n > len(out) { return -22 }
    if n == 0 { return 0 }
    let pi = magma_init_pi()
    mut rk = i64_buf(32)
    mut ctr = u8_buf(8)
    mut ks = u8_buf(8)
    magma_expand_key(key32, rk)
    buf_copy(ctr, 0, iv4, 0, 4)

    mut pos = 0
    while pos < n {
        magma_run(rk, pi, ctr, 0, ks, 0)
        mut take = n - pos
        if take > 8 { take = 8 }
        mut i = 0
        while i < take {
            out[pos + i] = (src[pos + i] & 255) ^ (ks[i] & 255)
            i += 1
        }
        gost_inc_be_range(ctr, 4, 7)
        pos += take
    }
    buf_fill(ctr, 0); buf_fill(ks, 0)
    mut zi = 0; while zi < 32 { rk[zi] = 0; zi += 1 }
    return n
}

// GOST R 34.13-2015 Magma-OMAC (CMAC, Rb = 0x1B = 27), writes 8-byte MAC to out8.
pub fn magma_omac(key32: u8_buf, msg: u8_buf, n: int, mut out8: u8_buf) -> int {
    if len(key32) < 32 || n < 0 || n > len(msg) || len(out8) < 8 { return -22 }
    let pi = magma_init_pi()
    mut rk = i64_buf(32)
    mut zero = u8_buf(8)
    mut rblk = u8_buf(8)
    mut k1 = u8_buf(8)
    mut k2 = u8_buf(8)
    mut st = u8_buf(8)
    mut blk = u8_buf(8)
    magma_expand_key(key32, rk)
    magma_run(rk, pi, zero, 0, rblk, 0)
    omac_dbl(rblk, 8, 27, k1)
    omac_dbl(k1, 8, 27, k2)

    if n == 0 {
        blk[0] = 128
        mut i = 0
        while i < 8 { blk[i] = (blk[i] & 255) ^ (k2[i] & 255); i += 1 }
        magma_run(rk, pi, blk, 0, out8, 0)
        buf_fill(rblk, 0); buf_fill(blk, 0); buf_fill(k1, 0); buf_fill(k2, 0)
        mut zi = 0; while zi < 32 { rk[zi] = 0; zi += 1 }
        return 8
    }

    let nblocks = (n + 7) / 8
    mut bi = 0
    while bi < nblocks - 1 {
        let off = bi * 8
        mut i = 0
        while i < 8 { blk[i] = (st[i] & 255) ^ (msg[off + i] & 255); i += 1 }
        magma_run(rk, pi, blk, 0, st, 0)
        bi += 1
    }
    let last_off = (nblocks - 1) * 8
    let rem = n - last_off
    buf_fill(blk, 0)
    buf_copy(blk, 0, msg, last_off, rem)
    if rem == 8 {
        mut i = 0
        while i < 8 { blk[i] = (st[i] & 255) ^ (blk[i] & 255) ^ (k1[i] & 255); i += 1 }
    } else {
        blk[rem] = 128
        mut i = 0
        while i < 8 { blk[i] = (st[i] & 255) ^ (blk[i] & 255) ^ (k2[i] & 255); i += 1 }
    }
    magma_run(rk, pi, blk, 0, out8, 0)
    buf_fill(rblk, 0); buf_fill(k1, 0); buf_fill(k2, 0); buf_fill(st, 0); buf_fill(blk, 0)
    mut zi = 0; while zi < 32 { rk[zi] = 0; zi += 1 }
    return 8
}

// ---------------- RFC 9058 MGM AEAD over Kuznyechik ----------------

// GF(2^128) multiplication modulo x^128 + x^7 + x^2 + x + 1 (0x87 = 135).
// Uses 4 x 32-bit big-endian limbs to avoid signed right shift issues.
fn mgm_mul128(a16: u8_buf, b16: u8_buf, mut out16: u8_buf) -> int {
    mut a0 = magma_ld32_be(a16, 0)
    mut a1 = magma_ld32_be(a16, 4)
    mut a2 = magma_ld32_be(a16, 8)
    mut a3 = magma_ld32_be(a16, 12)
    mut z0 = 0; mut z1 = 0; mut z2 = 0; mut z3 = 0
    mut wi = 3
    while wi >= 0 {
        let bw = magma_ld32_be(b16, wi * 4)
        mut bit = 0
        while bit < 32 {
            let m = 0 - ((bw >> bit) & 1)
            z0 = z0 ^ (a0 & m)
            z1 = z1 ^ (a1 & m)
            z2 = z2 ^ (a2 & m)
            z3 = z3 ^ (a3 & m)
            let hi = 0 - ((a0 >> 31) & 1)
            a0 = (((a0 << 1) & 4294967295) + ((a1 >> 31) & 1)) & 4294967295
            a1 = (((a1 << 1) & 4294967295) + ((a2 >> 31) & 1)) & 4294967295
            a2 = (((a2 << 1) & 4294967295) + ((a3 >> 31) & 1)) & 4294967295
            a3 = ((a3 << 1) & 4294967295) ^ (135 & hi)
            bit += 1
        }
        wi -= 1
    }
    magma_st32_be(out16, 0, z0)
    magma_st32_be(out16, 4, z1)
    magma_st32_be(out16, 8, z2)
    magma_st32_be(out16, 12, z3)
    return 0
}

fn mgm_st64_be(mut b: u8_buf, off: int, val: int) -> int {
    let hi = ((val >> 1) & 9223372036854775807) >> 31
    magma_st32_be(b, off, hi & 4294967295)
    magma_st32_be(b, off + 4, val & 4294967295)
    return 0
}

fn mgm_compute_tag(rk: u8_buf, pi: u8_buf, lc: u8_buf, icn16: u8_buf, aad: u8_buf, aad_len: int, ct: u8_buf, ct_len: int) -> u8_buf {
    mut z = u8_buf(16)
    mut z0 = u8_buf(16)
    buf_copy(z0, 0, icn16, 0, 16)
    z0[0] = ((z0[0] & 127) + 128) & 255
    kuz_enc_with_rk(rk, pi, lc, z0, 0, z)

    mut acc = u8_buf(16)
    mut h = u8_buf(16)
    mut prod = u8_buf(16)
    mut chunk = u8_buf(16)

    mut pos = 0
    while pos < aad_len {
        mut take = aad_len - pos
        if take > 16 { take = 16 }
        buf_fill(chunk, 0)
        buf_copy(chunk, 0, aad, pos, take)
        kuz_enc_with_rk(rk, pi, lc, z, 0, h)
        mgm_mul128(h, chunk, prod)
        mut i = 0
        while i < 16 { acc[i] = (acc[i] & 255) ^ (prod[i] & 255); i += 1 }
        gost_inc_be_range(z, 0, 7)
        pos += take
    }

    pos = 0
    while pos < ct_len {
        mut take = ct_len - pos
        if take > 16 { take = 16 }
        buf_fill(chunk, 0)
        buf_copy(chunk, 0, ct, pos, take)
        kuz_enc_with_rk(rk, pi, lc, z, 0, h)
        mgm_mul128(h, chunk, prod)
        mut i = 0
        while i < 16 { acc[i] = (acc[i] & 255) ^ (prod[i] & 255); i += 1 }
        gost_inc_be_range(z, 0, 7)
        pos += take
    }

    mut lens = u8_buf(16)
    mgm_st64_be(lens, 0, aad_len * 8)
    mgm_st64_be(lens, 8, ct_len * 8)
    kuz_enc_with_rk(rk, pi, lc, z, 0, h)
    mgm_mul128(h, lens, prod)
    mut i = 0
    while i < 16 { acc[i] = (acc[i] & 255) ^ (prod[i] & 255); i += 1 }

    mut tag = u8_buf(16)
    kuz_enc_with_rk(rk, pi, lc, acc, 0, tag)
    buf_fill(z, 0); buf_fill(z0, 0); buf_fill(acc, 0); buf_fill(h, 0); buf_fill(prod, 0); buf_fill(chunk, 0)
    return tag
}

fn mgm_xor_stream(rk: u8_buf, pi: u8_buf, lc: u8_buf, icn16: u8_buf, src: u8_buf, n: int, mut dst: u8_buf) -> int {
    mut y0 = u8_buf(16)
    mut y = u8_buf(16)
    mut ks = u8_buf(16)
    buf_copy(y0, 0, icn16, 0, 16)
    y0[0] = y0[0] & 127
    kuz_enc_with_rk(rk, pi, lc, y0, 0, y)
    mut pos = 0
    while pos < n {
        kuz_enc_with_rk(rk, pi, lc, y, 0, ks)
        mut take = n - pos
        if take > 16 { take = 16 }
        mut i = 0
        while i < take {
            dst[pos + i] = (src[pos + i] & 255) ^ (ks[i] & 255)
            i += 1
        }
        gost_inc_be_range(y, 8, 15)
        pos += take
    }
    buf_fill(y0, 0); buf_fill(y, 0); buf_fill(ks, 0)
    return 0
}

// RFC 9058 MGM-Kuznyechik seal. Writes ct (pt_len) + tag (16) to out. Returns pt_len + 16.
pub fn kuznyechik_mgm_seal(
    key32: u8_buf, icn16: u8_buf,
    aad: u8_buf, aad_len: int,
    pt: u8_buf, pt_len: int, mut out: u8_buf
) -> int {
    if len(key32) < 32 || len(icn16) < 16 || aad_len < 0 || aad_len > len(aad) { return -22 }
    if pt_len < 0 || pt_len > len(pt) || pt_len + 16 > len(out) { return -22 }
    let pi = streebog_init_pi()
    let lc = kuz_init_l_coeff()
    mut rk = u8_buf(160)
    kuz_expand_key(key32, pi, lc, rk)
    mgm_xor_stream(rk, pi, lc, icn16, pt, pt_len, out)
    mut tag = mgm_compute_tag(rk, pi, lc, icn16, aad, aad_len, out, pt_len)
    buf_copy(out, pt_len, tag, 0, 16)
    buf_fill(tag, 0); buf_fill(rk, 0)
    return pt_len + 16
}

// RFC 9058 MGM-Kuznyechik open. Constant-time tag verification; returns -5 and zeroizes out on mismatch.
pub fn kuznyechik_mgm_open(
    key32: u8_buf, icn16: u8_buf,
    aad: u8_buf, aad_len: int,
    ct: u8_buf, ct_len: int, mut out: u8_buf
) -> int {
    if len(key32) < 32 || len(icn16) < 16 || aad_len < 0 || aad_len > len(aad) { return -22 }
    if ct_len < 16 || ct_len > len(ct) { return -22 }
    let pt_len = ct_len - 16
    if pt_len > len(out) { return -22 }
    let pi = streebog_init_pi()
    let lc = kuz_init_l_coeff()
    mut rk = u8_buf(160)
    kuz_expand_key(key32, pi, lc, rk)
    mut want = mgm_compute_tag(rk, pi, lc, icn16, aad, aad_len, ct, pt_len)
    let ok = ct_eq_buf(want, 0, ct, pt_len, 16)
    buf_fill(want, 0)
    if ok == 0 {
        mut zi = 0
        while zi < pt_len { out[zi] = 0; zi += 1 }
        buf_fill(rk, 0)
        return -5
    }
    mgm_xor_stream(rk, pi, lc, icn16, ct, pt_len, out)
    buf_fill(rk, 0)
    return pt_len
}
