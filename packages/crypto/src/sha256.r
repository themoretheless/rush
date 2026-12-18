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

fn crypto_write_u32_hex_be(v: int, hex: u8_buf, mut dst: u8_buf, off: int) -> int {
    let x = v & 4294967295
    mut i = 0
    while i < 8 {
        dst[off + i] = hex[(x >> ((7 - i) * 4)) & 15]
        i += 1
    }
    return 8
}

fn crypto_write_u32_hex_le(v: int, hex: u8_buf, mut dst: u8_buf, off: int) -> int {
    let x = v & 4294967295
    mut b = 0
    while b < 4 {
        let bv = (x >> (b * 8)) & 255
        dst[off + b * 2] = hex[(bv >> 4) & 15]
        dst[off + b * 2 + 1] = hex[bv & 15]
        b += 1
    }
    return 8
}

// Pure-Rush SHA-256 (RFC 6234) returning 64 lowercase hex characters.
pub fn sha256_hex(src: u8_buf, off: int, n: int) -> str {
    if n < 0 || off < 0 || off + n > len(src) { return "" }
    let rem = (n + 9) % 64
    mut pad_len = n + 9
    if rem != 0 { pad_len += 64 - rem }
    mut msg = u8_buf(pad_len)
    if n > 0 { buf_copy(msg, 0, src, off, n) }
    msg[n] = 128
    let bit_len = n * 8
    mut li = 0
    while li < 8 {
        msg[pad_len - 1 - li] = (bit_len >> (li * 8)) & 255
        li += 1
    }

    mut h = i64_buf(8)
    h[0] = 1779033703; h[1] = 3144134277; h[2] = 1013904242; h[3] = 2773480762
    h[4] = 1359893119; h[5] = 2600822924; h[6] = 528734635;  h[7] = 1541459225

    mut k = i64_buf(64)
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

    mut w = i64_buf(64)
    mut blk = 0
    while blk < pad_len {
        mut t = 0
        while t < 16 {
            let b0 = msg[blk + t * 4] & 255
            let b1 = msg[blk + t * 4 + 1] & 255
            let b2 = msg[blk + t * 4 + 2] & 255
            let b3 = msg[blk + t * 4 + 3] & 255
            w[t] = ((b0 << 24) + (b1 << 16) + (b2 << 8) + b3) & 4294967295
            t += 1
        }
        while t < 64 {
            let w15 = w[t - 15]
            let w2 = w[t - 2]
            let s0 = (r32_rotr(w15, 7) ^ r32_rotr(w15, 18) ^ (w15 >> 3)) & 4294967295
            let s1 = (r32_rotr(w2, 17) ^ r32_rotr(w2, 19) ^ (w2 >> 10)) & 4294967295
            w[t] = (w[t - 16] + s0 + w[t - 7] + s1) & 4294967295
            t += 1
        }

        mut a = h[0]; mut b = h[1]; mut c = h[2]; mut d = h[3]
        mut e = h[4]; mut f = h[5]; mut g = h[6]; mut hv = h[7]
        mut r = 0
        while r < 64 {
            let s1 = (r32_rotr(e, 6) ^ r32_rotr(e, 11) ^ r32_rotr(e, 25)) & 4294967295
            let ch = ((e & f) ^ (r32_not(e) & g)) & 4294967295
            let temp1 = (hv + s1 + ch + k[r] + w[r]) & 4294967295
            let s0 = (r32_rotr(a, 2) ^ r32_rotr(a, 13) ^ r32_rotr(a, 22)) & 4294967295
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
        blk += 64
    }

    mut hex = u8_buf(20)
    let _wh = u8_write_str(hex, 0, "0123456789abcdef")
    mut out = u8_buf(68)
    mut oi = 0
    while oi < 8 {
        let _w8 = crypto_write_u32_hex_be(h[oi], hex, out, oi * 8)
        oi += 1
    }
    return str_from_u8(out, 0, 64)
}

pub fn sha256_str(s: str) -> str {
    let n = len(s)
    mut b = u8_buf(n + 4)
    if n > 0 { let _w = u8_write_str(b, 0, s) }
    return sha256_hex(b, 0, n)
}

// Pure-Rush MD5 (RFC 1321) returning 32 lowercase hex characters.
