// FIPS 197 AES Inverse Block, RFC 3602 AES-CBC, RFC 3686 AES-CTR, RFC 3394 AES-KW (Pure Rush)
// Reuses aes_init_sbox, aes_init_xtime2, aes_expand_key, aes_encrypt_with_rk from aes_gcm.r.

fn aes_init_inv_sbox(sbox: u8_buf) -> u8_buf {
    mut inv = u8_buf(256)
    mut i = 0
    while i < 256 {
        inv[sbox[i] & 255] = i
        i += 1
    }
    return inv
}

fn aes_gmul(a: int, b: int) -> int {
    mut x = a & 255
    mut y = b & 255
    mut p = 0
    mut i = 0
    while i < 8 {
        let m = 0 - (y & 1)
        p = p ^ (x & m)
        let hi = 0 - ((x >> 7) & 1)
        x = ((x << 1) & 255) ^ (27 & hi)
        y = (y >> 1) & 255
        i += 1
    }
    return p & 255
}

fn aes_decrypt_with_rk(rk: u8_buf, nr: int, inv_sbox: u8_buf, mut st: u8_buf, in16: u8_buf, in_off: int, mut out16: u8_buf) -> int {
    let r_last = nr * 16
    mut i = 0
    while i < 16 {
        st[i] = (in16[in_off + i] & 255) ^ (rk[r_last + i] & 255)
        i += 1
    }

    mut r = nr - 1
    while r >= 0 {
        // InvShiftRows
        mut t = st[13]; st[13] = st[9]; st[9] = st[5]; st[5] = st[1]; st[1] = t
        t = st[2]; st[2] = st[10]; st[10] = t
        t = st[6]; st[6] = st[14]; st[14] = t
        t = st[3]; st[3] = st[7]; st[7] = st[11]; st[11] = st[15]; st[15] = t
        // InvSubBytes
        i = 0
        while i < 16 { st[i] = inv_sbox[st[i] & 255] & 255; i += 1 }
        // AddRoundKey
        let ro = r * 16
        i = 0
        while i < 16 {
            st[i] = (st[i] & 255) ^ (rk[ro + i] & 255)
            i += 1
        }
        // InvMixColumns (skip after round 0)
        if r > 0 {
            mut c = 0
            while c < 16 {
                let a0 = st[c] & 255
                let a1 = st[c + 1] & 255
                let a2 = st[c + 2] & 255
                let a3 = st[c + 3] & 255
                st[c]     = aes_gmul(a0, 14) ^ aes_gmul(a1, 11) ^ aes_gmul(a2, 13) ^ aes_gmul(a3, 9)
                st[c + 1] = aes_gmul(a0, 9)  ^ aes_gmul(a1, 14) ^ aes_gmul(a2, 11) ^ aes_gmul(a3, 13)
                st[c + 2] = aes_gmul(a0, 13) ^ aes_gmul(a1, 9)  ^ aes_gmul(a2, 14) ^ aes_gmul(a3, 11)
                st[c + 3] = aes_gmul(a0, 11) ^ aes_gmul(a1, 13) ^ aes_gmul(a2, 9)  ^ aes_gmul(a3, 14)
                c += 4
            }
        }
        r -= 1
    }
    buf_copy(out16, 0, st, 0, 16)
    return 0
}

// FIPS 197 single-block AES-128 or AES-256 decryption.
pub fn aes_decrypt_block(key: u8_buf, key_len: int, in16: u8_buf, in_off: int, mut out16: u8_buf, out_off: int) -> int {
    if (key_len != 16 && key_len != 32) || len(key) < key_len { return -22 }
    if in_off < 0 || in_off > len(in16) - 16 || out_off < 0 || out_off > len(out16) - 16 { return -22 }
    let sbox = aes_init_sbox()
    let inv_sbox = aes_init_inv_sbox(sbox)
    mut rk = u8_buf(240)
    mut st = u8_buf(16)
    mut tmp = u8_buf(16)
    let nr = aes_expand_key(key, key_len, sbox, rk)
    if nr < 0 { buf_fill(rk, 0); return -22 }
    aes_decrypt_with_rk(rk, nr, inv_sbox, st, in16, in_off, tmp)
    buf_copy(out16, out_off, tmp, 0, 16)
    buf_fill(st, 0)
    buf_fill(tmp, 0)
    buf_fill(rk, 0)
    return 16
}

// RFC 3602 AES-128/256-CBC encrypt with PKCS#7 padding. Returns ciphertext length or negative error.
pub fn aes_cbc_encrypt(key: u8_buf, iv16: u8_buf, pt: u8_buf, pt_len: int, mut out: u8_buf) -> int {
    let key_len = len(key)
    if key_len != 16 && key_len != 32 { return -22 }
    if len(iv16) < 16 || pt_len < 0 || pt_len > len(pt) { return -22 }
    let pad = 16 - (pt_len % 16)
    let total = pt_len + pad
    if total > len(out) { return -22 }

    let sbox = aes_init_sbox()
    let xtime2 = aes_init_xtime2()
    mut rk = u8_buf(240)
    mut st = u8_buf(16)
    mut blk = u8_buf(16)
    mut prev = u8_buf(16)
    mut ct_blk = u8_buf(16)
    let nr = aes_expand_key(key, key_len, sbox, rk)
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
        aes_encrypt_with_rk(rk, nr, sbox, xtime2, st, blk, 0, ct_blk)
        buf_copy(out, pos, ct_blk, 0, 16)
        buf_copy(prev, 0, ct_blk, 0, 16)
        pos += 16
    }
    buf_fill(st, 0); buf_fill(blk, 0); buf_fill(prev, 0); buf_fill(ct_blk, 0); buf_fill(rk, 0)
    return total
}

// Branchless constant-time PKCS#7 padding validation over the final 16-byte block.
// Returns plaintext length on success, or -5 (after zeroizing out[0..ct_len]) on invalid padding.
fn pkcs7_unpad_ct(mut out: u8_buf, ct_len: int) -> int {
    let pad = out[ct_len - 1] & 255
    let gt16 = ((16 - pad) >> 63) & 1
    let eq0 = ((pad - 1) >> 63) & 1
    mut bad = gt16 ^ eq0 ^ (gt16 & eq0)
    mut pi = 0
    while pi < 16 {
        let in_pad_mask = ((pi - pad) >> 63) & 255
        let diff = ((out[ct_len - 1 - pi] & 255) ^ pad) & in_pad_mask
        bad += diff
        pi += 1
    }
    if bad != 0 {
        mut zi = 0
        while zi < ct_len { out[zi] = 0; zi += 1 }
        return -5
    }
    let pt_len = ct_len - pad
    mut z = pt_len
    while z < ct_len { out[z] = 0; z += 1 }
    return pt_len
}

// RFC 3602 AES-128/256-CBC decrypt with constant-time PKCS#7 unpadding.
// Returns plaintext length, -5 on bad padding (zeroizing out), or -22 on invalid args.
pub fn aes_cbc_decrypt(key: u8_buf, iv16: u8_buf, ct: u8_buf, ct_len: int, mut out: u8_buf) -> int {
    let key_len = len(key)
    if key_len != 16 && key_len != 32 { return -22 }
    if len(iv16) < 16 || ct_len <= 0 || ct_len > len(ct) || (ct_len % 16) != 0 { return -22 }
    if ct_len > len(out) { return -22 }

    let sbox = aes_init_sbox()
    let inv_sbox = aes_init_inv_sbox(sbox)
    mut rk = u8_buf(240)
    mut st = u8_buf(16)
    mut prev = u8_buf(16)
    mut dec = u8_buf(16)
    let nr = aes_expand_key(key, key_len, sbox, rk)
    buf_copy(prev, 0, iv16, 0, 16)

    mut next_prev = u8_buf(16)
    mut pos = 0
    while pos < ct_len {
        buf_copy(next_prev, 0, ct, pos, 16)
        aes_decrypt_with_rk(rk, nr, inv_sbox, st, ct, pos, dec)
        mut i = 0
        while i < 16 {
            out[pos + i] = (dec[i] & 255) ^ (prev[i] & 255)
            i += 1
        }
        buf_copy(prev, 0, next_prev, 0, 16)
        pos += 16
    }
    buf_fill(next_prev, 0)
    buf_fill(st, 0); buf_fill(prev, 0); buf_fill(dec, 0); buf_fill(rk, 0)
    return pkcs7_unpad_ct(out, ct_len)
}

fn aes_ctr_inc128_be(mut ctr: u8_buf) -> int {
    mut i = 15
    while i >= 0 {
        let v = (ctr[i] & 255) + 1
        ctr[i] = v & 255
        if v < 256 { return 0 }
        i -= 1
    }
    return 0
}

// RFC 3686 AES-128/256-CTR stream XOR with 128-bit big-endian counter increment.
pub fn aes_ctr_xor(key: u8_buf, iv16: u8_buf, src: u8_buf, n: int, mut out: u8_buf) -> int {
    let key_len = len(key)
    if key_len != 16 && key_len != 32 { return -22 }
    if len(iv16) < 16 || n < 0 || n > len(src) || n > len(out) { return -22 }
    if n == 0 { return 0 }

    let sbox = aes_init_sbox()
    let xtime2 = aes_init_xtime2()
    mut rk = u8_buf(240)
    mut st = u8_buf(16)
    mut ctr = u8_buf(16)
    mut ks = u8_buf(16)
    let nr = aes_expand_key(key, key_len, sbox, rk)
    buf_copy(ctr, 0, iv16, 0, 16)

    mut pos = 0
    while pos < n {
        aes_encrypt_with_rk(rk, nr, sbox, xtime2, st, ctr, 0, ks)
        mut take = n - pos
        if take > 16 { take = 16 }
        mut i = 0
        while i < take {
            out[pos + i] = (src[pos + i] & 255) ^ (ks[i] & 255)
            i += 1
        }
        aes_ctr_inc128_be(ctr)
        pos += take
    }
    buf_fill(st, 0); buf_fill(ctr, 0); buf_fill(ks, 0); buf_fill(rk, 0)
    return n
}

// RFC 3394 AES Key Wrap with default IV 0xA6A6A6A6A6A6A6A6.
// pt_len must be a positive multiple of 8 (>= 16). Writes pt_len + 8 bytes to out.
pub fn aes_kw_wrap(kek: u8_buf, pt: u8_buf, pt_len: int, mut out: u8_buf) -> int {
    let key_len = len(kek)
    if key_len != 16 && key_len != 32 { return -22 }
    if pt_len < 16 || (pt_len % 8) != 0 || pt_len > len(pt) || pt_len + 8 > len(out) { return -22 }
    let n = pt_len / 8

    let sbox = aes_init_sbox()
    let xtime2 = aes_init_xtime2()
    mut rk = u8_buf(240)
    mut st = u8_buf(16)
    mut a = u8_buf(8)
    mut b = u8_buf(16)
    mut inp = u8_buf(16)
    let nr = aes_expand_key(kek, key_len, sbox, rk)

    mut i = 0
    while i < 8 { a[i] = 166; i += 1 }
    buf_copy(out, 8, pt, 0, pt_len)

    mut j = 0
    while j <= 5 {
        i = 1
        while i <= n {
            let t = n * j + i
            buf_copy(inp, 0, a, 0, 8)
            buf_copy(inp, 8, out, i * 8, 8)
            aes_encrypt_with_rk(rk, nr, sbox, xtime2, st, inp, 0, b)
            mut k = 0
            while k < 8 {
                let shift = (7 - k) * 8
                a[k] = (b[k] & 255) ^ ((t >> shift) & 255)
                k += 1
            }
            buf_copy(out, i * 8, b, 8, 8)
            i += 1
        }
        j += 1
    }
    buf_copy(out, 0, a, 0, 8)
    buf_fill(st, 0); buf_fill(a, 0); buf_fill(b, 0); buf_fill(inp, 0); buf_fill(rk, 0)
    return pt_len + 8
}

// RFC 3394 AES Key Unwrap with default IV 0xA6A6A6A6A6A6A6A6.
// Returns pt_len (= ct_len - 8), -5 on integrity failure (zeroizing out), or -22 on invalid args.
pub fn aes_kw_unwrap(kek: u8_buf, ct: u8_buf, ct_len: int, mut out: u8_buf) -> int {
    let key_len = len(kek)
    if key_len != 16 && key_len != 32 { return -22 }
    if ct_len < 24 || (ct_len % 8) != 0 || ct_len > len(ct) || ct_len - 8 > len(out) { return -22 }
    let n = (ct_len / 8) - 1
    let pt_len = n * 8

    let sbox = aes_init_sbox()
    let inv_sbox = aes_init_inv_sbox(sbox)
    mut rk = u8_buf(240)
    mut st = u8_buf(16)
    mut a = u8_buf(8)
    mut b = u8_buf(16)
    mut inp = u8_buf(16)
    let nr = aes_expand_key(kek, key_len, sbox, rk)

    buf_copy(a, 0, ct, 0, 8)
    buf_copy(out, 0, ct, 8, pt_len)

    mut j = 5
    while j >= 0 {
        mut i = n
        while i >= 1 {
            let t = n * j + i
            mut k = 0
            while k < 8 {
                let shift = (7 - k) * 8
                inp[k] = (a[k] & 255) ^ ((t >> shift) & 255)
                k += 1
            }
            buf_copy(inp, 8, out, (i - 1) * 8, 8)
            aes_decrypt_with_rk(rk, nr, inv_sbox, st, inp, 0, b)
            buf_copy(a, 0, b, 0, 8)
            buf_copy(out, (i - 1) * 8, b, 8, 8)
            i -= 1
        }
        j -= 1
    }
    buf_fill(st, 0); buf_fill(b, 0); buf_fill(inp, 0); buf_fill(rk, 0)

    mut want_iv = u8_buf(8)
    mut wi = 0
    while wi < 8 { want_iv[wi] = 166; wi += 1 }
    let ok = ct_eq_buf(a, 0, want_iv, 0, 8)
    buf_fill(a, 0)
    if ok == 0 {
        mut zi = 0
        while zi < pt_len { out[zi] = 0; zi += 1 }
        return -5
    }
    return pt_len
}
