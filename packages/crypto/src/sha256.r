// RFC 6234 SHA-256 (Pure Rush)

fn r32_rotr(x: int, n: int) -> int {
    let v = x & 4294967295
    return ((v >> n) + ((v << (32 - n)) & 4294967295)) & 4294967295
}

fn r32_rotl(x: int, n: int) -> int {
    let v = x & 4294967295
    return (((v << n) & 4294967295) + (v >> (32 - n))) & 4294967295
}

fn r32_or(a: int, b: int) -> int {
    let x = a & 4294967295
    let y = b & 4294967295
    return ((x ^ y) + (x & y)) & 4294967295
}

fn r32_not(a: int) -> int {
    return (a & 4294967295) ^ 4294967295
}

fn crypto_hex_nibble(v: int) -> int {
    if v < 10 { return 48 + v }
    return 87 + v
}

fn crypto_write_u32_hex_le(v: int, mut dst: u8_buf, off: int) -> int {
    let x = v & 4294967295
    mut b = 0
    while b < 4 {
        let bv = (x >> (b * 8)) & 255
        dst[off + b * 2] = crypto_hex_nibble((bv >> 4) & 15)
        dst[off + b * 2 + 1] = crypto_hex_nibble(bv & 15)
        b += 1
    }
    return 8
}

fn crypto_bytes_to_hex(src: u8_buf, off: int, n: int) -> str {
    if n <= 0 { return "" }
    mut out = u8_buf(n * 2)
    mut i = 0
    while i < n {
        let bv = src[off + i] & 255
        out[i * 2] = crypto_hex_nibble((bv >> 4) & 15)
        out[i * 2 + 1] = crypto_hex_nibble(bv & 15)
        i += 1
    }
    return str_from_u8(out, 0, n * 2)
}

fn sha256_init_h(mut h: i64_buf) {
    h[0] = 1779033703; h[1] = 3144134277; h[2] = 1013904242; h[3] = 2773480762
    h[4] = 1359893119; h[5] = 2600822924; h[6] = 528734635;  h[7] = 1541459225
}

fn sha256_init_k(mut k: i64_buf) {
    k[0] = 1116352408; k[1] = 1899447441; k[2] = 3049323471; k[3] = 3921009573
    k[4] = 961987163;  k[5] = 1508970993; k[6] = 2453635748; k[7] = 2870763221
    k[8] = 3624381080; k[9] = 310598401;  k[10] = 607225278;  k[11] = 1426881987
    k[12] = 1925078388; k[13] = 2162078206; k[14] = 2614888103; k[15] = 3248222580
    k[16] = 3835390401; k[17] = 4022224774; k[18] = 264347078;  k[19] = 604807628
    k[20] = 770255983;  k[21] = 1249150122; k[22] = 1555081692; k[23] = 1996064986
    k[24] = 2554220882; k[25] = 2821834349; k[26] = 2952996808; k[27] = 3210313671
    k[28] = 3336571891; k[29] = 3584528711; k[30] = 113926993;  k[31] = 338241895
    k[32] = 666307205;  k[33] = 773529912;  k[34] = 1294757372; k[35] = 1396182291
    k[36] = 1695183700; k[37] = 1986661051; k[38] = 2177026350; k[39] = 2456956037
    k[40] = 2730485921; k[41] = 2820302411; k[42] = 3259730800; k[43] = 3345764771
    k[44] = 3516065817; k[45] = 3600352804; k[46] = 4094571909; k[47] = 275423344
    k[48] = 430227734;  k[49] = 506948616;  k[50] = 659060556;  k[51] = 883997877
    k[52] = 958139571;  k[53] = 1322822218; k[54] = 1537002063; k[55] = 1747873779
    k[56] = 1955562222; k[57] = 2024104815; k[58] = 2227730452; k[59] = 2361852424
    k[60] = 2428436474; k[61] = 2756734187; k[62] = 3204031479; k[63] = 3329325298
}

fn sha256_compress(mut h: i64_buf, src: u8_buf, blk: int, k: i64_buf, mut w: i64_buf) {
    mut t = 0
    while t < 16 {
        let p = blk + t * 4
        let b0 = src[p] & 255
        let b1 = src[p + 1] & 255
        let b2 = src[p + 2] & 255
        let b3 = src[p + 3] & 255
        w[t] = ((b0 << 24) + (b1 << 16) + (b2 << 8) + b3) & 4294967295
        t += 1
    }
    while t < 64 {
        let w15 = w[t - 15]
        let w2 = w[t - 2]
        let s0 = (((w15 >> 7) + ((w15 << 25) & 4294967295)) ^ ((w15 >> 18) + ((w15 << 14) & 4294967295)) ^ (w15 >> 3)) & 4294967295
        let s1 = (((w2 >> 17) + ((w2 << 15) & 4294967295)) ^ ((w2 >> 19) + ((w2 << 13) & 4294967295)) ^ (w2 >> 10)) & 4294967295
        w[t] = (w[t - 16] + s0 + w[t - 7] + s1) & 4294967295
        t += 1
    }

    mut a = h[0]; mut b = h[1]; mut c = h[2]; mut d = h[3]
    mut e = h[4]; mut f = h[5]; mut g = h[6]; mut hv = h[7]
    mut r = 0
    while r < 64 {
        let s1 = (((e >> 6) + ((e << 26) & 4294967295)) ^ ((e >> 11) + ((e << 21) & 4294967295)) ^ ((e >> 25) + ((e << 7) & 4294967295))) & 4294967295
        let ch = ((e & f) ^ ((e ^ 4294967295) & g)) & 4294967295
        let temp1 = (hv + s1 + ch + k[r] + w[r]) & 4294967295
        let s0 = (((a >> 2) + ((a << 30) & 4294967295)) ^ ((a >> 13) + ((a << 19) & 4294967295)) ^ ((a >> 22) + ((a << 10) & 4294967295))) & 4294967295
        let maj = ((a & b) ^ (a & c) ^ (b & c)) & 4294967295
        let temp2 = (s0 + maj) & 4294967295
        hv = g
        g = f
        f = e
        e = (d + temp1) & 4294967295
        d = c
        c = b
        b = a
        a = (temp1 + temp2) & 4294967295
        r += 1
    }
    h[0] = (h[0] + a) & 4294967295
    h[1] = (h[1] + b) & 4294967295
    h[2] = (h[2] + c) & 4294967295
    h[3] = (h[3] + d) & 4294967295
    h[4] = (h[4] + e) & 4294967295
    h[5] = (h[5] + f) & 4294967295
    h[6] = (h[6] + g) & 4294967295
    h[7] = (h[7] + hv) & 4294967295
}

fn sha256_store_be(h: i64_buf, mut out: u8_buf, out_off: int) {
    mut oi = 0
    while oi < 8 {
        let hv_w = h[oi] & 4294967295
        out[out_off + oi * 4] = (hv_w >> 24) & 255
        out[out_off + oi * 4 + 1] = (hv_w >> 16) & 255
        out[out_off + oi * 4 + 2] = (hv_w >> 8) & 255
        out[out_off + oi * 4 + 3] = hv_w & 255
        oi += 1
    }
}

// Finalizes SHA-256 given initial state h, remaining bytes src[off..off+rem] (rem < 64), and total byte length.
struct _Sha256Scratch {
    k: i64_buf,
    w: i64_buf,
    tail: u8_buf,
}

fn sha256_finalize_state(mut h: i64_buf, src: u8_buf, off: int, rem: int, total_bytes: int, mut sc: _Sha256Scratch) {
    buf_fill(sc.tail, 0)
    if rem > 0 { buf_copy(sc.tail, 0, src, off, rem) }
    sc.tail[rem] = 128
    mut pad_len = 64
    if rem + 9 > 64 { pad_len = 128 }
    let bit_len = total_bytes * 8
    mut li = 0
    while li < 8 {
        sc.tail[pad_len - 1 - li] = (bit_len >> (li * 8)) & 255
        li += 1
    }
    sha256_compress(h, sc.tail, 0, sc.k, sc.w)
    if pad_len == 128 { sha256_compress(h, sc.tail, 64, sc.k, sc.w) }
}

// Pure-Rush SHA-256 (RFC 6234) writing 32 raw digest bytes to out[out_off..out_off+32].
// Streams full 64-byte blocks with zero full-message copy.
pub fn sha256_bytes(src: u8_buf, off: int, n: int, mut out: u8_buf, out_off: int) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off || out_off < 0 || out_off + 32 > len(out) { return -1 }
    mut h = i64_buf(8)
    mut sc = _Sha256Scratch { k: i64_buf(64), w: i64_buf(64), tail: u8_buf(128) }
    sha256_init_h(h)
    sha256_init_k(sc.k)
    mut pos = off
    mut left = n
    while left >= 64 {
        sha256_compress(h, src, pos, sc.k, sc.w)
        pos += 64
        left -= 64
    }
    sha256_finalize_state(h, src, pos, left, n, sc)
    sha256_store_be(h, out, out_off)
    return 32
}

// Pure-Rush SHA-256 (RFC 6234) returning 64 lowercase hex characters.
pub fn sha256_hex(src: u8_buf, off: int, n: int) -> str {
    mut digest = u8_buf(32)
    if sha256_bytes(src, off, n, digest, 0) != 32 { return "" }
    return crypto_bytes_to_hex(digest, 0, 32)
}

pub fn sha256_str(s: str) -> str {
    let n = len(s)
    mut b = u8_buf(n + 4)
    if n > 0 { let _w = u8_write_str(b, 0, s) }
    return sha256_hex(b, 0, n)
}
