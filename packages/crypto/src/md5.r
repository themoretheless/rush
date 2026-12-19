// RFC 1321 MD5 (Pure Rush)

fn md5_compress(mut state: i64_buf, src: u8_buf, blk: int, t: i64_buf, s: i64_buf, mut m: i64_buf) {
    mut j = 0
    while j < 16 {
        m[j] = u8_le(src, blk + j * 4, 4) & 4294967295
        j += 1
    }
    mut a = state[0]; mut b = state[1]; mut c = state[2]; mut d = state[3]
    mut i = 0
    while i < 16 {
        let f = ((b & c) ^ ((b ^ 4294967295) & d)) & 4294967295
        let rot = s[i & 3]
        let sum = (a + f + t[i] + m[i]) & 4294967295
        a = d; d = c; c = b
        b = (b + (((sum << rot) & 4294967295) + (sum >> (32 - rot)))) & 4294967295
        i += 1
    }
    while i < 32 {
        let f = ((d & b) ^ ((d ^ 4294967295) & c)) & 4294967295
        let g = (5 * i + 1) & 15
        let rot = s[4 + (i & 3)]
        let sum = (a + f + t[i] + m[g]) & 4294967295
        a = d; d = c; c = b
        b = (b + (((sum << rot) & 4294967295) + (sum >> (32 - rot)))) & 4294967295
        i += 1
    }
    while i < 48 {
        let f = (b ^ c ^ d) & 4294967295
        let g = (3 * i + 5) & 15
        let rot = s[8 + (i & 3)]
        let sum = (a + f + t[i] + m[g]) & 4294967295
        a = d; d = c; c = b
        b = (b + (((sum << rot) & 4294967295) + (sum >> (32 - rot)))) & 4294967295
        i += 1
    }
    while i < 64 {
        let nd = (d ^ 4294967295) & 4294967295
        let f = (c ^ ((b ^ nd) + (b & nd))) & 4294967295
        let g = (7 * i) & 15
        let rot = s[12 + (i & 3)]
        let sum = (a + f + t[i] + m[g]) & 4294967295
        a = d; d = c; c = b
        b = (b + (((sum << rot) & 4294967295) + (sum >> (32 - rot)))) & 4294967295
        i += 1
    }
    state[0] = (state[0] + a) & 4294967295
    state[1] = (state[1] + b) & 4294967295
    state[2] = (state[2] + c) & 4294967295
    state[3] = (state[3] + d) & 4294967295
}

// Pure-Rush MD5 (RFC 1321) writing 16 raw digest bytes to out[out_off..out_off+16].
pub fn md5_bytes(src: u8_buf, off: int, n: int, mut out: u8_buf, out_off: int) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off || out_off < 0 || out_off + 16 > len(out) { return -1 }
    mut t = i64_buf(64)
    t[0] = 3614090360;  t[1] = 3905402710;  t[2] = 606105819;   t[3] = 3250441966
    t[4] = 4118548399;  t[5] = 1200080426;  t[6] = 2821735955;  t[7] = 4249261313
    t[8] = 1770035416;  t[9] = 2336552879;  t[10] = 4294925233; t[11] = 2304563134
    t[12] = 1804603682; t[13] = 4254626195; t[14] = 2792965006; t[15] = 1236535329
    t[16] = 4129170786; t[17] = 3225465664; t[18] = 643717713;  t[19] = 3921069994
    t[20] = 3593408605; t[21] = 38016083;   t[22] = 3634488961; t[23] = 3889429448
    t[24] = 568446438;  t[25] = 3275163606; t[26] = 4107603335; t[27] = 1163531501
    t[28] = 2850285829; t[29] = 4243563512; t[30] = 1735328473; t[31] = 2368359562
    t[32] = 4294588738; t[33] = 2272392833; t[34] = 1839030562; t[35] = 4259657740
    t[36] = 2763975236; t[37] = 1272893353; t[38] = 4139469664; t[39] = 3200236656
    t[40] = 681279174;  t[41] = 3936430074; t[42] = 3572445317; t[43] = 76029189
    t[44] = 3654602809; t[45] = 3873151461; t[46] = 530742520;  t[47] = 3299628645
    t[48] = 4096336452; t[49] = 1126891415; t[50] = 2878612391; t[51] = 4237533241
    t[52] = 1700485571; t[53] = 2399980690; t[54] = 4293915773; t[55] = 2240044497
    t[56] = 1873313359; t[57] = 4264355552; t[58] = 2734768916; t[59] = 1309151649
    t[60] = 4149444226; t[61] = 3174756917; t[62] = 718787259;  t[63] = 3951481745

    mut s = i64_buf(16)
    s[0] = 7; s[1] = 12; s[2] = 17; s[3] = 22
    s[4] = 5; s[5] = 9;  s[6] = 14; s[7] = 20
    s[8] = 4; s[9] = 11; s[10] = 16; s[11] = 23
    s[12] = 6; s[13] = 10; s[14] = 15; s[15] = 21

    mut state = i64_buf(4)
    state[0] = 1732584193
    state[1] = 4023233417
    state[2] = 2562383102
    state[3] = 271733878

    mut m = i64_buf(16)
    mut pos = off
    mut left = n
    while left >= 64 {
        md5_compress(state, src, pos, t, s, m)
        pos += 64
        left -= 64
    }
    mut tail = u8_buf(128)
    if left > 0 { buf_copy(tail, 0, src, pos, left) }
    tail[left] = 128
    mut pad_len = 64
    if left + 9 > 64 { pad_len = 128 }
    u8_put_le(tail, pad_len - 8, 8, n * 8)
    md5_compress(state, tail, 0, t, s, m)
    if pad_len == 128 { md5_compress(state, tail, 64, t, s, m) }

    u8_put_le(out, out_off, 4, state[0])
    u8_put_le(out, out_off + 4, 4, state[1])
    u8_put_le(out, out_off + 8, 4, state[2])
    u8_put_le(out, out_off + 12, 4, state[3])
    return 16
}

pub fn md5_hex(src: u8_buf, off: int, n: int) -> str {
    mut digest = u8_buf(16)
    if md5_bytes(src, off, n, digest, 0) != 16 { return "" }
    return crypto_bytes_to_hex(digest, 0, 16)
}

pub fn md5_str(s: str) -> str {
    let n = len(s)
    mut b = u8_buf(n + 4)
    if n > 0 { let _w = u8_write_str(b, 0, s) }
    return md5_hex(b, 0, n)
}

