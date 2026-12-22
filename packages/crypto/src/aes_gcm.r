// FIPS 197 AES-128 / AES-256 and NIST SP 800-38D AES-GCM (Pure Rush)

fn aes_init_sbox() -> u8_buf {
    mut s = u8_buf(256)
    s[0] = 99;   s[1] = 124;  s[2] = 119;  s[3] = 123;  s[4] = 242;  s[5] = 107;  s[6] = 111;  s[7] = 197
    s[8] = 48;   s[9] = 1;    s[10] = 103; s[11] = 43;  s[12] = 254; s[13] = 215; s[14] = 171; s[15] = 118
    s[16] = 202; s[17] = 130; s[18] = 201; s[19] = 125; s[20] = 250; s[21] = 89;  s[22] = 71;  s[23] = 240
    s[24] = 173; s[25] = 212; s[26] = 162; s[27] = 175; s[28] = 156; s[29] = 164; s[30] = 114; s[31] = 192
    s[32] = 183; s[33] = 253; s[34] = 147; s[35] = 38;  s[36] = 54;  s[37] = 63;  s[38] = 247; s[39] = 204
    s[40] = 52;  s[41] = 165; s[42] = 229; s[43] = 241; s[44] = 113; s[45] = 216; s[46] = 49;  s[47] = 21
    s[48] = 4;   s[49] = 199; s[50] = 35;  s[51] = 195; s[52] = 24;  s[53] = 150; s[54] = 5;   s[55] = 154
    s[56] = 7;   s[57] = 18;  s[58] = 128; s[59] = 226; s[60] = 235; s[61] = 39;  s[62] = 178; s[63] = 117
    s[64] = 9;   s[65] = 131; s[66] = 44;  s[67] = 26;  s[68] = 27;  s[69] = 110; s[70] = 90;  s[71] = 160
    s[72] = 82;  s[73] = 59;  s[74] = 214; s[75] = 179; s[76] = 41;  s[77] = 227; s[78] = 47;  s[79] = 132
    s[80] = 83;  s[81] = 209; s[82] = 0;   s[83] = 237; s[84] = 32;  s[85] = 252; s[86] = 177; s[87] = 91
    s[88] = 106; s[89] = 203; s[90] = 190; s[91] = 57;  s[92] = 74;  s[93] = 76;  s[94] = 88;  s[95] = 207
    s[96] = 208; s[97] = 239; s[98] = 170; s[99] = 251; s[100] = 67; s[101] = 77; s[102] = 51; s[103] = 133
    s[104] = 69; s[105] = 249; s[106] = 2;  s[107] = 127; s[108] = 80; s[109] = 60; s[110] = 159; s[111] = 168
    s[112] = 81; s[113] = 163; s[114] = 64; s[115] = 143; s[116] = 146; s[117] = 157; s[118] = 56; s[119] = 245
    s[120] = 188; s[121] = 182; s[122] = 218; s[123] = 33; s[124] = 16; s[125] = 255; s[126] = 243; s[127] = 210
    s[128] = 205; s[129] = 12; s[130] = 19; s[131] = 236; s[132] = 95; s[133] = 151; s[134] = 68; s[135] = 23
    s[136] = 196; s[137] = 167; s[138] = 126; s[139] = 61; s[140] = 100; s[141] = 93; s[142] = 25; s[143] = 115
    s[144] = 96; s[145] = 129; s[146] = 79; s[147] = 220; s[148] = 34; s[149] = 42; s[150] = 144; s[151] = 136
    s[152] = 70; s[153] = 238; s[154] = 184; s[155] = 20; s[156] = 222; s[157] = 94; s[158] = 11; s[159] = 219
    s[160] = 224; s[161] = 50; s[162] = 58; s[163] = 10; s[164] = 73; s[165] = 6;  s[166] = 36; s[167] = 92
    s[168] = 194; s[169] = 211; s[170] = 172; s[171] = 98; s[172] = 145; s[173] = 149; s[174] = 228; s[175] = 121
    s[176] = 231; s[177] = 200; s[178] = 55; s[179] = 109; s[180] = 141; s[181] = 213; s[182] = 78; s[183] = 169
    s[184] = 108; s[185] = 86; s[186] = 244; s[187] = 234; s[188] = 101; s[189] = 122; s[190] = 174; s[191] = 8
    s[192] = 186; s[193] = 120; s[194] = 37; s[195] = 46; s[196] = 28; s[197] = 166; s[198] = 180; s[199] = 198
    s[200] = 232; s[201] = 221; s[202] = 116; s[203] = 31; s[204] = 75; s[205] = 189; s[206] = 139; s[207] = 138
    s[208] = 112; s[209] = 62; s[210] = 181; s[211] = 102; s[212] = 72; s[213] = 3;  s[214] = 246; s[215] = 14
    s[216] = 97; s[217] = 53; s[218] = 87; s[219] = 185; s[220] = 134; s[221] = 193; s[222] = 29; s[223] = 158
    s[224] = 225; s[225] = 248; s[226] = 152; s[227] = 17; s[228] = 105; s[229] = 217; s[230] = 142; s[231] = 148
    s[232] = 155; s[233] = 30; s[234] = 135; s[235] = 233; s[236] = 206; s[237] = 85; s[238] = 40; s[239] = 223
    s[240] = 140; s[241] = 161; s[242] = 137; s[243] = 13; s[244] = 191; s[245] = 230; s[246] = 66; s[247] = 104
    s[248] = 65; s[249] = 153; s[250] = 45; s[251] = 15; s[252] = 176; s[253] = 84; s[254] = 187; s[255] = 22
    return s
}

fn aes_xtime(x: int) -> int {
    let b = x & 255
    mut r = (b << 1) & 255
    if (b & 128) != 0 { r = r ^ 27 }
    return r
}

fn aes_init_xtime2() -> u8_buf {
    mut t = u8_buf(256)
    mut i = 0
    while i < 256 {
        t[i] = aes_xtime(i)
        i += 1
    }
    return t
}

fn aes_expand_key(key: u8_buf, key_len: int, sbox: u8_buf, mut rk: u8_buf) -> int {
    mut nk = 4
    mut nr = 10
    if key_len == 32 { nk = 8; nr = 14 }
    else if key_len != 16 { return -1 }

    let total_bytes = 16 * (nr + 1)
    buf_copy(rk, 0, key, 0, key_len)
    mut rcon = 1
    mut off = key_len
    mut tmp = u8_buf(4)
    while off < total_bytes {
        tmp[0] = rk[off - 4] & 255
        tmp[1] = rk[off - 3] & 255
        tmp[2] = rk[off - 2] & 255
        tmp[3] = rk[off - 1] & 255
        let word_idx = off / 4
        if (word_idx % nk) == 0 {
            let t0 = tmp[0]
            tmp[0] = (sbox[tmp[1] & 255] & 255) ^ rcon
            tmp[1] = sbox[tmp[2] & 255] & 255
            tmp[2] = sbox[tmp[3] & 255] & 255
            tmp[3] = sbox[t0 & 255] & 255
            rcon = aes_xtime(rcon)
        } else if nk == 8 && (word_idx % nk) == 4 {
            tmp[0] = sbox[tmp[0] & 255] & 255
            tmp[1] = sbox[tmp[1] & 255] & 255
            tmp[2] = sbox[tmp[2] & 255] & 255
            tmp[3] = sbox[tmp[3] & 255] & 255
        }
        rk[off] = (rk[off - key_len] & 255) ^ (tmp[0] & 255)
        rk[off + 1] = (rk[off + 1 - key_len] & 255) ^ (tmp[1] & 255)
        rk[off + 2] = (rk[off + 2 - key_len] & 255) ^ (tmp[2] & 255)
        rk[off + 3] = (rk[off + 3 - key_len] & 255) ^ (tmp[3] & 255)
        off += 4
    }
    buf_fill(tmp, 0)
    return nr
}

fn aes_encrypt_with_rk(rk: u8_buf, nr: int, sbox: u8_buf, xtime2: u8_buf, mut st: u8_buf, in16: u8_buf, in_off: int, mut out16: u8_buf) {
    mut i = 0
    while i < 16 {
        st[i] = (in16[in_off + i] & 255) ^ (rk[i] & 255)
        i += 1
    }

    mut r = 1
    while r <= nr {
        // SubBytes
        i = 0
        while i < 16 { st[i] = sbox[st[i] & 255] & 255; i += 1 }
        // ShiftRows (column-major layout)
        mut t = st[1]; st[1] = st[5]; st[5] = st[9]; st[9] = st[13]; st[13] = t
        t = st[2]; st[2] = st[10]; st[10] = t
        t = st[6]; st[6] = st[14]; st[14] = t
        t = st[15]; st[15] = st[11]; st[11] = st[7]; st[7] = st[3]; st[3] = t
        // MixColumns (skip on final round)
        if r < nr {
            mut c = 0
            while c < 16 {
                let a0 = st[c] & 255
                let a1 = st[c + 1] & 255
                let a2 = st[c + 2] & 255
                let a3 = st[c + 3] & 255
                let tx = a0 ^ a1 ^ a2 ^ a3
                st[c] = a0 ^ tx ^ (xtime2[a0 ^ a1] & 255)
                st[c + 1] = a1 ^ tx ^ (xtime2[a1 ^ a2] & 255)
                st[c + 2] = a2 ^ tx ^ (xtime2[a2 ^ a3] & 255)
                st[c + 3] = a3 ^ tx ^ (xtime2[a3 ^ a0] & 255)
                c += 4
            }
        }
        // AddRoundKey
        let ro = r * 16
        i = 0
        while i < 16 {
            st[i] = (st[i] & 255) ^ (rk[ro + i] & 255)
            i += 1
        }
        r += 1
    }
    buf_copy(out16, 0, st, 0, 16)
    return 0
}

// FIPS 197 single-block AES-128 or AES-256 encryption.
pub fn aes_encrypt_block(key: u8_buf, key_len: int, in16: u8_buf, in_off: int, mut out16: u8_buf, out_off: int) -> int {
    if (key_len != 16 && key_len != 32) || len(key) < key_len { return -22 }
    if in_off < 0 || in_off + 16 > len(in16) || out_off < 0 || out_off + 16 > len(out16) { return -22 }
    let sbox = aes_init_sbox()
    let xtime2 = aes_init_xtime2()
    mut rk = u8_buf(240)
    mut st = u8_buf(16)
    mut tmp = u8_buf(16)
    let nr = aes_expand_key(key, key_len, sbox, rk)
    if nr < 0 { return -22 }
    aes_encrypt_with_rk(rk, nr, sbox, xtime2, st, in16, in_off, tmp)
    buf_copy(out16, out_off, tmp, 0, 16)
    buf_fill(st, 0)
    buf_fill(tmp, 0)
    buf_fill(rk, 0)
    return 16
}

// GHASH multiplication over GF(2^128) using 4 x 32-bit big-endian limbs.
fn gcm_ld32_be(b: u8_buf, off: int) -> int {
    return (((b[off] & 255) << 24) + ((b[off + 1] & 255) << 16) + ((b[off + 2] & 255) << 8) + (b[off + 3] & 255)) & 4294967295
}

fn gcm_st32_be(mut b: u8_buf, off: int, v: int) {
    let x = v & 4294967295
    b[off] = (x >> 24) & 255
    b[off + 1] = (x >> 16) & 255
    b[off + 2] = (x >> 8) & 255
    b[off + 3] = x & 255
    return 0
}

fn gcm_st64_be(mut b: u8_buf, off: int, v: int) {
    gcm_st32_be(b, off, (v >> 32) & 4294967295)
    gcm_st32_be(b, off + 4, v & 4294967295)
    return 0
}

struct GcmCtx {
    rk: u8_buf,
    nr: int,
    sbox: u8_buf,
    xtime2: u8_buf,
    htab: i64_buf,
    rtab: i64_buf,
    j0: u8_buf
}

fn gcm_build_tables(h0: int, h1: int, h2: int, h3: int, mut htab: i64_buf, mut rtab: i64_buf) {
    // 4-bit reduction table rtab[k] = reduction into word 0 when shifting k out of LSBs
    mut k = 0
    while k < 16 {
        mut w0 = 0
        mut rem = k
        mut s = 0
        while s < 4 {
            let lsb = rem & 1
            rem = (rem >> 1) & 15
            let rw = (w0 >> 1) & 4294967295
            if lsb != 0 { w0 = rw ^ 3774873600 } else { w0 = rw }
            s += 1
        }
        rtab[k] = w0 & 4294967295
        k += 1
    }
    // htab[0..4] = 0, htab[8*4..] = H, then halve down for 4, 2, 1
    htab[32] = h0 & 4294967295
    htab[33] = h1 & 4294967295
    htab[34] = h2 & 4294967295
    htab[35] = h3 & 4294967295
    mut b = 4
    while b >= 1 {
        let p = b * 2 * 4
        let q = b * 4
        let v0 = htab[p]; let v1 = htab[p + 1]; let v2 = htab[p + 2]; let v3 = htab[p + 3]
        let lsb = v3 & 1
        htab[q + 3] = ((v3 >> 1) + ((v2 & 1) << 31)) & 4294967295
        htab[q + 2] = ((v2 >> 1) + ((v1 & 1) << 31)) & 4294967295
        htab[q + 1] = ((v1 >> 1) + ((v0 & 1) << 31)) & 4294967295
        mut nv0 = (v0 >> 1) & 4294967295
        if lsb != 0 { nv0 = nv0 ^ 3774873600 }
        htab[q] = nv0
        b = b >> 1
    }
    // Fill all combinations via XOR
    b = 2
    while b < 16 {
        mut j = 1
        while j < b {
            let dst = (b + j) * 4
            let a_off = b * 4
            let j_off = j * 4
            htab[dst] = htab[a_off] ^ htab[j_off]
            htab[dst + 1] = htab[a_off + 1] ^ htab[j_off + 1]
            htab[dst + 2] = htab[a_off + 2] ^ htab[j_off + 2]
            htab[dst + 3] = htab[a_off + 3] ^ htab[j_off + 3]
            j += 1
        }
        b = b * 2
    }
    return 0
}

// 4-bit Shoup GHASH multiplication over GF(2^128): 32 iterations, zero branches.
fn gcm_mul_tab(mut x: i64_buf, htab: i64_buf, rtab: i64_buf) {
    mut z0 = 0; mut z1 = 0; mut z2 = 0; mut z3 = 0
    mut wi = 3
    while wi >= 0 {
        let xw = x[wi] & 4294967295
        mut s = 0
        while s < 32 {
            let nib = (xw >> s) & 15
            let rem = z3 & 15
            z3 = ((z3 >> 4) + ((z2 & 15) << 28)) & 4294967295
            z2 = ((z2 >> 4) + ((z1 & 15) << 28)) & 4294967295
            z1 = ((z1 >> 4) + ((z0 & 15) << 28)) & 4294967295
            z0 = ((z0 >> 4) ^ rtab[rem]) & 4294967295
            let h_off = nib * 4
            z0 = z0 ^ htab[h_off]
            z1 = z1 ^ htab[h_off + 1]
            z2 = z2 ^ htab[h_off + 2]
            z3 = z3 ^ htab[h_off + 3]
            s += 4
        }
        wi -= 1
    }
    x[0] = z0 & 4294967295
    x[1] = z1 & 4294967295
    x[2] = z2 & 4294967295
    x[3] = z3 & 4294967295
    return 0
}

// Zero-copy GHASH update: processes full 16-byte blocks directly from data[off..off+n].
fn gcm_ghash_update(mut acc: i64_buf, htab: i64_buf, rtab: i64_buf, data: u8_buf, off: int, n: int) {
    mut pos = 0
    while pos + 16 <= n {
        let p = off + pos
        acc[0] = (acc[0] ^ gcm_ld32_be(data, p)) & 4294967295
        acc[1] = (acc[1] ^ gcm_ld32_be(data, p + 4)) & 4294967295
        acc[2] = (acc[2] ^ gcm_ld32_be(data, p + 8)) & 4294967295
        acc[3] = (acc[3] ^ gcm_ld32_be(data, p + 12)) & 4294967295
        gcm_mul_tab(acc, htab, rtab)
        pos += 16
    }
    if pos < n {
        mut blk = u8_buf(16)
        buf_copy(blk, 0, data, off + pos, n - pos)
        acc[0] = (acc[0] ^ gcm_ld32_be(blk, 0)) & 4294967295
        acc[1] = (acc[1] ^ gcm_ld32_be(blk, 4)) & 4294967295
        acc[2] = (acc[2] ^ gcm_ld32_be(blk, 8)) & 4294967295
        acc[3] = (acc[3] ^ gcm_ld32_be(blk, 12)) & 4294967295
        gcm_mul_tab(acc, htab, rtab)
        buf_fill(blk, 0)
    }
    return 0
}

fn gcm_inc32(mut ctr: u8_buf) {
    let v = (gcm_ld32_be(ctr, 12) + 1) & 4294967295
    gcm_st32_be(ctr, 12, v)
    return 0
}

fn gcm_init_j0(htab: i64_buf, rtab: i64_buf, nonce: u8_buf, nonce_len: int, mut j0: u8_buf) {
    if nonce_len == 12 {
        buf_copy(j0, 0, nonce, 0, 12)
        j0[12] = 0; j0[13] = 0; j0[14] = 0; j0[15] = 1
        return 0
    }
    mut acc = i64_buf(4)
    if nonce_len > 0 { gcm_ghash_update(acc, htab, rtab, nonce, 0, nonce_len) }
    mut lens = u8_buf(16)
    gcm_st64_be(lens, 8, nonce_len * 8)
    gcm_ghash_update(acc, htab, rtab, lens, 0, 16)
    gcm_st32_be(j0, 0, acc[0])
    gcm_st32_be(j0, 4, acc[1])
    gcm_st32_be(j0, 8, acc[2])
    gcm_st32_be(j0, 12, acc[3])
    return 0
}

fn gcm_ctx_init(key: u8_buf, nonce: u8_buf, nonce_len: int) -> GcmCtx {
    mut sbox = aes_init_sbox()
    mut xtime2 = aes_init_xtime2()
    mut rk = u8_buf(240)
    mut st = u8_buf(16)
    let nr = aes_expand_key(key, len(key), sbox, rk)
    mut zero = u8_buf(16)
    mut h_bytes = u8_buf(16)
    aes_encrypt_with_rk(rk, nr, sbox, xtime2, st, zero, 0, h_bytes)
    buf_fill(st, 0)
    mut htab = i64_buf(64)
    mut rtab = i64_buf(16)
    gcm_build_tables(
        gcm_ld32_be(h_bytes, 0), gcm_ld32_be(h_bytes, 4),
        gcm_ld32_be(h_bytes, 8), gcm_ld32_be(h_bytes, 12),
        htab, rtab
    )
    buf_fill(h_bytes, 0)
    mut j0 = u8_buf(16)
    gcm_init_j0(htab, rtab, nonce, nonce_len, j0)
    return GcmCtx { rk: rk, nr: nr, sbox: sbox, xtime2: xtime2, htab: htab, rtab: rtab, j0: j0 }
}

fn gcm_ctx_zero(mut ctx: GcmCtx) {
    buf_fill(ctx.rk, 0)
    buf_fill(ctx.j0, 0)
    buf_fill(ctx.htab, 0)    // multiples of the authentication key
    return 0
}

fn aes_gctr_0(mut ctx: GcmCtx, src: u8_buf, src_off: int, n: int, mut dst: u8_buf) {
    if n <= 0 { return 0 }
    mut ctr = u8_buf(16)
    buf_copy(ctr, 0, ctx.j0, 0, 16)
    mut ks = u8_buf(16)
    mut st = u8_buf(16)
    mut pos = 0
    while pos < n {
        gcm_inc32(ctr)
        aes_encrypt_with_rk(ctx.rk, ctx.nr, ctx.sbox, ctx.xtime2, st, ctr, 0, ks)
        mut take = n - pos
        if take > 16 { take = 16 }
        mut i = 0
        while i < take {
            dst[pos + i] = (src[src_off + pos + i] & 255) ^ (ks[i] & 255)
            i += 1
        }
        pos += take
    }
    buf_fill(st, 0)
    buf_fill(ctr, 0)
    buf_fill(ks, 0)
    return 0
}

fn gcm_compute_tag(
    mut ctx: GcmCtx,
    aad: u8_buf, aad_len: int,
    ct: u8_buf, ct_len: int,
    mut tag16: u8_buf
) {
    mut acc = i64_buf(4)
    if aad_len > 0 { gcm_ghash_update(acc, ctx.htab, ctx.rtab, aad, 0, aad_len) }
    if ct_len > 0 { gcm_ghash_update(acc, ctx.htab, ctx.rtab, ct, 0, ct_len) }
    mut lens = u8_buf(16)
    gcm_st64_be(lens, 0, aad_len * 8)
    gcm_st64_be(lens, 8, ct_len * 8)
    gcm_ghash_update(acc, ctx.htab, ctx.rtab, lens, 0, 16)
    mut s = u8_buf(16)
    mut st = u8_buf(16)
    aes_encrypt_with_rk(ctx.rk, ctx.nr, ctx.sbox, ctx.xtime2, st, ctx.j0, 0, s)
    buf_fill(st, 0)
    mut g = u8_buf(16)
    gcm_st32_be(g, 0, acc[0])
    gcm_st32_be(g, 4, acc[1])
    gcm_st32_be(g, 8, acc[2])
    gcm_st32_be(g, 12, acc[3])
    mut i = 0
    while i < 16 {
        tag16[i] = (g[i] & 255) ^ (s[i] & 255)
        i += 1
    }
    buf_fill(s, 0)
    buf_fill(g, 0)
    buf_fill(acc, 0)
    buf_fill(lens, 0)
    return 0
}

// NIST SP 800-38D AES-GCM seal (key_len = len(key), 16 or 32). Writes ciphertext + 16-byte tag to out[0..pt_len+16].
// Returns pt_len + 16 on success, or negative error code.
pub fn aes_gcm_seal(
    key: u8_buf,
    nonce: u8_buf, nonce_len: int,
    aad: u8_buf, aad_len: int,
    pt: u8_buf, pt_len: int,
    mut out: u8_buf
) -> int {
    let key_len = len(key)
    if key_len != 16 && key_len != 32 { return -22 }
    if nonce_len <= 0 || nonce_len > len(nonce) { return -22 }
    if aad_len < 0 || aad_len > len(aad) { return -22 }
    if pt_len < 0 || pt_len > len(pt) { return -22 }
    if len(out) < 16 || pt_len > len(out) - 16 { return -22 }

    mut ctx = gcm_ctx_init(key, nonce, nonce_len)
    aes_gctr_0(ctx, pt, 0, pt_len, out)
    mut tag16 = u8_buf(16)
    gcm_compute_tag(ctx, aad, aad_len, out, pt_len, tag16)
    buf_copy(out, pt_len, tag16, 0, 16)
    buf_fill(tag16, 0)
    gcm_ctx_zero(ctx)
    return pt_len + 16
}

// NIST SP 800-38D AES-GCM open (key_len = len(key), 16 or 32). Verifies tag in constant time.
// Returns plaintext length on success, -5 on tag mismatch (zeroizing out), or -22 on invalid args.
pub fn aes_gcm_open(
    key: u8_buf,
    nonce: u8_buf, nonce_len: int,
    aad: u8_buf, aad_len: int,
    ct: u8_buf, ct_len: int,
    mut out: u8_buf
) -> int {
    let key_len = len(key)
    if key_len != 16 && key_len != 32 { return -22 }
    if nonce_len <= 0 || nonce_len > len(nonce) { return -22 }
    if aad_len < 0 || aad_len > len(aad) { return -22 }
    if ct_len < 16 || ct_len > len(ct) { return -22 }
    let pt_len = ct_len - 16
    if pt_len > len(out) { return -22 }

    mut ctx = gcm_ctx_init(key, nonce, nonce_len)
    mut want = u8_buf(16)
    gcm_compute_tag(ctx, aad, aad_len, ct, pt_len, want)
    let ok = ct_eq_buf(want, 0, ct, pt_len, 16)
    buf_fill(want, 0)
    if ok == 0 {
        mut zi = 0
        while zi < pt_len { out[zi] = 0; zi += 1 }
        gcm_ctx_zero(ctx)
        return -5
    }
    aes_gctr_0(ctx, ct, 0, pt_len, out)
    gcm_ctx_zero(ctx)
    return pt_len
}

pub fn aes128_gcm_seal(key16: u8_buf, nonce12: u8_buf, aad: u8_buf, aad_len: int, pt: u8_buf, pt_len: int, mut out: u8_buf) -> int {
    return aes_gcm_seal(key16, nonce12, 12, aad, aad_len, pt, pt_len, out)
}

pub fn aes128_gcm_open(key16: u8_buf, nonce12: u8_buf, aad: u8_buf, aad_len: int, ct: u8_buf, ct_len: int, mut out: u8_buf) -> int {
    return aes_gcm_open(key16, nonce12, 12, aad, aad_len, ct, ct_len, out)
}

pub fn aes256_gcm_seal(key32: u8_buf, nonce12: u8_buf, aad: u8_buf, aad_len: int, pt: u8_buf, pt_len: int, mut out: u8_buf) -> int {
    return aes_gcm_seal(key32, nonce12, 12, aad, aad_len, pt, pt_len, out)
}

pub fn aes256_gcm_open(key32: u8_buf, nonce12: u8_buf, aad: u8_buf, aad_len: int, ct: u8_buf, ct_len: int, mut out: u8_buf) -> int {
    return aes_gcm_open(key32, nonce12, 12, aad, aad_len, ct, ct_len, out)
}
