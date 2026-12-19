// FIPS 180-4 SHA-512 and RFC 2104 HMAC-SHA512 (Pure Rush)
// 64-bit words are stored as pairs of unsigned 32-bit limbs (hi, lo) in i64_buf
// so Rush's signed arithmetic >> never sign-extends bit 63 and all literals fit in u32.

fn s512_init_k() -> i64_buf {
    mut k = i64_buf(160)
    k[0] = 1116352408;  k[1] = 3609767458
    k[2] = 1899447441;  k[3] = 602891725
    k[4] = 3049323471;  k[5] = 3964484399
    k[6] = 3921009573;  k[7] = 2173295548
    k[8] = 961987163;   k[9] = 4081628472
    k[10] = 1508970993; k[11] = 3053834265
    k[12] = 2453635748; k[13] = 2937671579
    k[14] = 2870763221; k[15] = 3664609560
    k[16] = 3624381080; k[17] = 2734883394
    k[18] = 310598401;  k[19] = 1164996542
    k[20] = 607225278;  k[21] = 1323610764
    k[22] = 1426881987; k[23] = 3590304994
    k[24] = 1925078388; k[25] = 4068182383
    k[26] = 2162078206; k[27] = 991336113
    k[28] = 2614888103; k[29] = 633803317
    k[30] = 3248222580; k[31] = 3479774868
    k[32] = 3835390401; k[33] = 2666613458
    k[34] = 4022224774; k[35] = 944711139
    k[36] = 264347078;  k[37] = 2341262773
    k[38] = 604807628;  k[39] = 2007800933
    k[40] = 770255983;  k[41] = 1495990901
    k[42] = 1249150122; k[43] = 1856431235
    k[44] = 1555081692; k[45] = 3175218132
    k[46] = 1996064986; k[47] = 2198950837
    k[48] = 2554220882; k[49] = 3999719339
    k[50] = 2821834349; k[51] = 766784016
    k[52] = 2952996808; k[53] = 2566594879
    k[54] = 3210313671; k[55] = 3203337956
    k[56] = 3336571891; k[57] = 1034457026
    k[58] = 3584528711; k[59] = 2466948901
    k[60] = 113926993;  k[61] = 3758326383
    k[62] = 338241895;  k[63] = 168717936
    k[64] = 666307205;  k[65] = 1188179964
    k[66] = 773529912;  k[67] = 1546045734
    k[68] = 1294757372; k[69] = 1522805485
    k[70] = 1396182291; k[71] = 2643833823
    k[72] = 1695183700; k[73] = 2343527390
    k[74] = 1986661051; k[75] = 1014477480
    k[76] = 2177026350; k[77] = 1206759142
    k[78] = 2456956037; k[79] = 344077627
    k[80] = 2730485921; k[81] = 1290863460
    k[82] = 2820302411; k[83] = 3158454273
    k[84] = 3259730800; k[85] = 3505952657
    k[86] = 3345764771; k[87] = 106217008
    k[88] = 3516065817; k[89] = 3606008344
    k[90] = 3600352804; k[91] = 1432725776
    k[92] = 4094571909; k[93] = 1467031594
    k[94] = 275423344;  k[95] = 851169720
    k[96] = 430227734;  k[97] = 3100823752
    k[98] = 506948616;  k[99] = 1363258195
    k[100] = 659060556; k[101] = 3750685593
    k[102] = 883997877; k[103] = 3785050280
    k[104] = 958139571; k[105] = 3318307427
    k[106] = 1322822218; k[107] = 3812723403
    k[108] = 1537002063; k[109] = 2003034995
    k[110] = 1747873779; k[111] = 3602036899
    k[112] = 1955562222; k[113] = 1575990012
    k[114] = 2024104815; k[115] = 1125592928
    k[116] = 2227730452; k[117] = 2716904306
    k[118] = 2361852424; k[119] = 442776044
    k[120] = 2428436474; k[121] = 593698344
    k[122] = 2756734187; k[123] = 3733110249
    k[124] = 3204031479; k[125] = 2999351573
    k[126] = 3329325298; k[127] = 3815920427
    k[128] = 3391569614; k[129] = 3928383900
    k[130] = 3515267271; k[131] = 566280711
    k[132] = 3940187606; k[133] = 3454069534
    k[134] = 4118630271; k[135] = 4000239992
    k[136] = 116418474;  k[137] = 1914138554
    k[138] = 174292421;  k[139] = 2731055270
    k[140] = 289380356;  k[141] = 3203993006
    k[142] = 460393269;  k[143] = 320620315
    k[144] = 685471733;  k[145] = 587496836
    k[146] = 852142971;  k[147] = 1086792851
    k[148] = 1017036298; k[149] = 365543100
    k[150] = 1126000580; k[151] = 2618297676
    k[152] = 1288033470; k[153] = 3409855158
    k[154] = 1501505948; k[155] = 4234509866
    k[156] = 1607167915; k[157] = 987167468
    k[158] = 1816402316; k[159] = 1246189591
    return k
}

// Inlined FIPS 180-4 SHA-512 single-block compression using disjoint-bitfield + and scalar locals.
fn s512_compress_block(mut h: i64_buf, k: i64_buf, mut w: i64_buf, src: u8_buf, blk: int) {
    mut i = 0
    while i < 16 {
        let p = blk + i * 8
        w[i * 2] = ((src[p] & 255) << 24) + ((src[p + 1] & 255) << 16) + ((src[p + 2] & 255) << 8) + (src[p + 3] & 255)
        w[i * 2 + 1] = ((src[p + 4] & 255) << 24) + ((src[p + 5] & 255) << 16) + ((src[p + 6] & 255) << 8) + (src[p + 7] & 255)
        i += 1
    }
    while i < 80 {
        let xh = w[(i - 15) * 2]
        let xl = w[(i - 15) * 2 + 1]
        // s0 = rotr(1) ^ rotr(8) ^ shr(7)
        let s0h = ((xh >> 1) + ((xl << 31) & 4294967295)) ^ ((xh >> 8) + ((xl << 24) & 4294967295)) ^ (xh >> 7)
        let s0l = ((xl >> 1) + ((xh << 31) & 4294967295)) ^ ((xl >> 8) + ((xh << 24) & 4294967295)) ^ ((xl >> 7) + ((xh << 25) & 4294967295))

        let yh = w[(i - 2) * 2]
        let yl = w[(i - 2) * 2 + 1]
        // s1 = rotr(19) ^ rotr(61) ^ shr(6)
        let s1h = ((yh >> 19) + ((yl << 13) & 4294967295)) ^ ((yl >> 29) + ((yh << 3) & 4294967295)) ^ (yh >> 6)
        let s1l = ((yl >> 19) + ((yh << 13) & 4294967295)) ^ ((yh >> 29) + ((yl << 3) & 4294967295)) ^ ((yl >> 6) + ((yh << 26) & 4294967295))

        let wl = w[(i - 16) * 2 + 1] + s0l + w[(i - 7) * 2 + 1] + s1l
        w[i * 2] = (w[(i - 16) * 2] + s0h + w[(i - 7) * 2] + s1h + ((wl >> 32) & 3)) & 4294967295
        w[i * 2 + 1] = wl & 4294967295
        i += 1
    }

    mut ah = h[0];  mut al = h[1]
    mut bh = h[2];  mut bl = h[3]
    mut ch = h[4];  mut cl = h[5]
    mut dh = h[6];  mut dl = h[7]
    mut eh = h[8];  mut el = h[9]
    mut fh = h[10]; mut fl = h[11]
    mut gh = h[12]; mut gl = h[13]
    mut hh = h[14]; mut hl = h[15]

    mut rd = 0
    while rd < 80 {
        let r2 = rd * 2
        // BigSigma1(e) = rotr(14) ^ rotr(18) ^ rotr(41)
        let bs1h = ((eh >> 14) + ((el << 18) & 4294967295)) ^ ((eh >> 18) + ((el << 14) & 4294967295)) ^ ((el >> 9) + ((eh << 23) & 4294967295))
        let bs1l = ((el >> 14) + ((eh << 18) & 4294967295)) ^ ((el >> 18) + ((eh << 14) & 4294967295)) ^ ((eh >> 9) + ((el << 23) & 4294967295))
        let ch_h = (eh & fh) ^ ((eh ^ 4294967295) & gh)
        let ch_l = (el & fl) ^ ((el ^ 4294967295) & gl)

        let t1l = hl + bs1l + ch_l + k[r2 + 1] + w[r2 + 1]
        let t1h = (hh + bs1h + ch_h + k[r2] + w[r2] + ((t1l >> 32) & 7)) & 4294967295
        let t1l_m = t1l & 4294967295

        // BigSigma0(a) = rotr(28) ^ rotr(34) ^ rotr(39)
        let bs0h = ((ah >> 28) + ((al << 4) & 4294967295)) ^ ((al >> 2) + ((ah << 30) & 4294967295)) ^ ((al >> 7) + ((ah << 25) & 4294967295))
        let bs0l = ((al >> 28) + ((ah << 4) & 4294967295)) ^ ((ah >> 2) + ((al << 30) & 4294967295)) ^ ((ah >> 7) + ((al << 25) & 4294967295))
        let maj_h = (ah & bh) ^ (ah & ch) ^ (bh & ch)
        let maj_l = (al & bl) ^ (al & cl) ^ (bl & cl)
        let t2l = bs0l + maj_l
        let t2h = (bs0h + maj_h + ((t2l >> 32) & 1)) & 4294967295

        hh = gh; hl = gl
        gh = fh; gl = fl
        fh = eh; fl = el
        let nel = dl + t1l_m
        eh = (dh + t1h + ((nel >> 32) & 1)) & 4294967295
        el = nel & 4294967295
        dh = ch; dl = cl
        ch = bh; cl = bl
        bh = ah; bl = al
        let nal = t1l_m + (t2l & 4294967295)
        ah = (t1h + t2h + ((nal >> 32) & 1)) & 4294967295
        al = nal & 4294967295
        rd += 1
    }

    let s0 = h[1] + al; h[0] = (h[0] + ah + ((s0 >> 32) & 1)) & 4294967295; h[1] = s0 & 4294967295
    let s2 = h[3] + bl; h[2] = (h[2] + bh + ((s2 >> 32) & 1)) & 4294967295; h[3] = s2 & 4294967295
    let s4 = h[5] + cl; h[4] = (h[4] + ch + ((s4 >> 32) & 1)) & 4294967295; h[5] = s4 & 4294967295
    let s6 = h[7] + dl; h[6] = (h[6] + dh + ((s6 >> 32) & 1)) & 4294967295; h[7] = s6 & 4294967295
    let s8 = h[9] + el; h[8] = (h[8] + eh + ((s8 >> 32) & 1)) & 4294967295; h[9] = s8 & 4294967295
    let s10 = h[11] + fl; h[10] = (h[10] + fh + ((s10 >> 32) & 1)) & 4294967295; h[11] = s10 & 4294967295
    let s12 = h[13] + gl; h[12] = (h[12] + gh + ((s12 >> 32) & 1)) & 4294967295; h[13] = s12 & 4294967295
    let s14 = h[15] + hl; h[14] = (h[14] + hh + ((s14 >> 32) & 1)) & 4294967295; h[15] = s14 & 4294967295
    return 0
}

fn s512_finish_iv(mut h: i64_buf, src: u8_buf, off: int, n: int, words: int, mut out: u8_buf, out_off: int) -> int {
    let k = s512_init_k()
    mut w = i64_buf(160)

    mut pos = 0
    while pos + 128 <= n {
        s512_compress_block(h, k, w, src, off + pos)
        pos += 128
    }

    let rem = n - pos
    mut tail_len = 128
    if rem >= 112 { tail_len = 256 }
    mut tail = u8_buf(tail_len)
    if rem > 0 { buf_copy(tail, 0, src, off + pos, rem) }
    tail[rem] = 128
    let bit_len = n * 8
    mut li = 0
    while li < 8 {
        tail[tail_len - 1 - li] = (bit_len >> (li * 8)) & 255
        li += 1
    }
    s512_compress_block(h, k, w, tail, 0)
    if tail_len == 256 {
        s512_compress_block(h, k, w, tail, 128)
    }
    buf_fill(tail, 0)

    mut oi = 0
    while oi < words {
        let hv = h[oi * 2] & 4294967295
        let lv = h[oi * 2 + 1] & 4294967295
        let p = out_off + oi * 8
        out[p] = (hv >> 24) & 255
        out[p + 1] = (hv >> 16) & 255
        out[p + 2] = (hv >> 8) & 255
        out[p + 3] = hv & 255
        out[p + 4] = (lv >> 24) & 255
        out[p + 5] = (lv >> 16) & 255
        out[p + 6] = (lv >> 8) & 255
        out[p + 7] = lv & 255
        oi += 1
    }
    mut zi = 0
    while zi < 160 { w[zi] = 0; zi += 1 }
    zi = 0
    while zi < 16 { h[zi] = 0; zi += 1 }
    return words * 8
}

// Pure-Rush SHA-512 (FIPS 180-4) writing 64 raw digest bytes to out[out_off..out_off+64].
// Zero-copy over full 128-byte blocks; only allocates a 256-byte tail for padding.
pub fn sha512_bytes(src: u8_buf, off: int, n: int, mut out: u8_buf, out_off: int) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off || out_off < 0 || len(out) < 64 || out_off > len(out) - 64 { return -1 }

    mut h = i64_buf(16)
    h[0] = 1779033703;  h[1] = 4089235720
    h[2] = 3144134277;  h[3] = 2227873595
    h[4] = 1013904242;  h[5] = 4271175723
    h[6] = 2773480762;  h[7] = 1595750129
    h[8] = 1359893119;  h[9] = 2917565137
    h[10] = 2600822924; h[11] = 725511199
    h[12] = 528734635;  h[13] = 4215389547
    h[14] = 1541459225; h[15] = 327033209

    return s512_finish_iv(h, src, off, n, 8, out, out_off)
}

// Pure-Rush SHA-384 (FIPS 180-4) writing 48 raw digest bytes to out[out_off..out_off+48].
pub fn sha384_bytes(src: u8_buf, off: int, n: int, mut out: u8_buf, out_off: int) -> int {
    if n < 0 || off < 0 || off + n > len(src) || out_off < 0 || out_off + 48 > len(out) { return -1 }

    mut h = i64_buf(16)
    h[0] = 3418070365;  h[1] = 3238371032
    h[2] = 1654270250;  h[3] = 914150663
    h[4] = 2438529370;  h[5] = 812702999
    h[6] = 355462360;   h[7] = 4144912697
    h[8] = 1731405415;  h[9] = 4290775857
    h[10] = 2394180231; h[11] = 1750603025
    h[12] = 3675008525; h[13] = 1694076839
    h[14] = 1203062813; h[15] = 3204075428

    return s512_finish_iv(h, src, off, n, 6, out, out_off)
}

pub fn sha384_hex(src: u8_buf, off: int, n: int) -> str {
    mut digest = u8_buf(48)
    if sha384_bytes(src, off, n, digest, 0) != 48 { return "" }
    let s = crypto_bytes_to_hex(digest, 0, 48)
    buf_fill(digest, 0)
    return s
}

pub fn sha384_str(s: str) -> str {
    let n = len(s)
    mut b = u8_buf(n + 4)
    if n > 0 { let _w = u8_write_str(b, 0, s) }
    return sha384_hex(b, 0, n)
}

pub fn sha512_hex(src: u8_buf, off: int, n: int) -> str {
    mut digest = u8_buf(64)
    if sha512_bytes(src, off, n, digest, 0) != 64 { return "" }
    let s = crypto_bytes_to_hex(digest, 0, 64)
    buf_fill(digest, 0)
    return s
}

pub fn sha512_str(s: str) -> str {
    let n = len(s)
    mut b = u8_buf(n + 4)
    if n > 0 { let _w = u8_write_str(b, 0, s) }
    return sha512_hex(b, 0, n)
}

// RFC 2104 HMAC-SHA512 writing 64 raw MAC bytes to out[out_off..out_off+64].
// Zeroizes intermediate key/pad buffers before returning.
pub fn hmac_sha512_bytes(
    key: u8_buf, k_off: int, k_len: int,
    msg: u8_buf, m_off: int, m_len: int,
    mut out: u8_buf, out_off: int
) -> int {
    if k_len < 0 || k_off < 0 || k_off + k_len > len(key) { return -1 }
    if m_len < 0 || m_off < 0 || m_off + m_len > len(msg) { return -1 }
    if out_off < 0 || out_off + 64 > len(out) { return -1 }

    mut kblk = u8_buf(128)
    if k_len > 128 {
        if sha512_bytes(key, k_off, k_len, kblk, 0) != 64 { return -1 }
    } else if k_len > 0 {
        buf_copy(kblk, 0, key, k_off, k_len)
    }

    mut inner = u8_buf(128 + m_len)
    mut i = 0
    while i < 128 {
        inner[i] = (kblk[i] & 255) ^ 54
        i += 1
    }
    if m_len > 0 {
        buf_copy(inner, 128, msg, m_off, m_len)
    }

    mut outer = u8_buf(192)
    i = 0
    while i < 128 {
        outer[i] = (kblk[i] & 255) ^ 92
        i += 1
    }
    buf_fill(kblk, 0)

    let r1 = sha512_bytes(inner, 0, 128 + m_len, outer, 128)
    buf_fill(inner, 0)
    if r1 != 64 {
        buf_fill(outer, 0)
        return -1
    }
    let r2 = sha512_bytes(outer, 0, 192, out, out_off)
    buf_fill(outer, 0)
    return r2
}

pub fn hmac_sha512_hex(
    key: u8_buf, k_off: int, k_len: int,
    msg: u8_buf, m_off: int, m_len: int
) -> str {
    mut mac = u8_buf(64)
    if hmac_sha512_bytes(key, k_off, k_len, msg, m_off, m_len, mac, 0) != 64 { return "" }
    let s = crypto_bytes_to_hex(mac, 0, 64)
    buf_fill(mac, 0)
    return s
}

// RFC 2104 / RFC 4231 HMAC-SHA384 writing 48 raw MAC bytes to out[out_off..out_off+48].
pub fn hmac_sha384_bytes(
    key: u8_buf, k_off: int, k_len: int,
    msg: u8_buf, m_off: int, m_len: int,
    mut out: u8_buf, out_off: int
) -> int {
    if k_len < 0 || k_off < 0 || k_off + k_len > len(key) { return -1 }
    if m_len < 0 || m_off < 0 || m_off + m_len > len(msg) { return -1 }
    if out_off < 0 || out_off + 48 > len(out) { return -1 }

    mut kblk = u8_buf(128)
    if k_len > 128 {
        if sha384_bytes(key, k_off, k_len, kblk, 0) != 48 { return -1 }
    } else if k_len > 0 {
        buf_copy(kblk, 0, key, k_off, k_len)
    }

    mut inner = u8_buf(128 + m_len)
    mut i = 0
    while i < 128 {
        inner[i] = (kblk[i] & 255) ^ 54
        i += 1
    }
    if m_len > 0 {
        buf_copy(inner, 128, msg, m_off, m_len)
    }

    mut outer = u8_buf(176)
    i = 0
    while i < 128 {
        outer[i] = (kblk[i] & 255) ^ 92
        i += 1
    }
    buf_fill(kblk, 0)

    let r1 = sha384_bytes(inner, 0, 128 + m_len, outer, 128)
    buf_fill(inner, 0)
    if r1 != 48 {
        buf_fill(outer, 0)
        return -1
    }
    let r2 = sha384_bytes(outer, 0, 176, out, out_off)
    buf_fill(outer, 0)
    return r2
}

pub fn hmac_sha384_hex(
    key: u8_buf, k_off: int, k_len: int,
    msg: u8_buf, m_off: int, m_len: int
) -> str {
    mut mac = u8_buf(48)
    if hmac_sha384_bytes(key, k_off, k_len, msg, m_off, m_len, mac, 0) != 48 { return "" }
    let s = crypto_bytes_to_hex(mac, 0, 48)
    buf_fill(mac, 0)
    return s
}
