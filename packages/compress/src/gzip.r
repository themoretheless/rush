// RFC 1952 Gzip Encoder & Multi-Member Decoder

pub fn gzip_decode(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    max_out: int
) -> int {
    if n < 18 || off < 0 || off + n > len(src) { return compress_err() }
    let end = off + n
    mut cur = off
    mut total_out = 0
    mut ep = i64_buf(2)
    mut dcap = max_out
    if dcap > len(dst) { dcap = len(dst) }

    // RFC 1952 multi-member concatenated gzip loop
    while cur < end {
        if end - cur < 18 { return compress_err() }
        if (src[cur] & 255) != 31 || (src[cur + 1] & 255) != 139 || (src[cur + 2] & 255) != 8 {
            return compress_err()
        }
        let flg = src[cur + 3] & 255
        if (flg & 224) != 0 { return compress_err() }
        let limit_hdr = end - 8
        mut p = cur + 10
        if (flg & 4) != 0 {
            if p + 2 > limit_hdr { return compress_err() }
            let xlen = (src[p] & 255) + ((src[p + 1] & 255) << 8)
            p += 2 + xlen
            if p > limit_hdr { return compress_err() }
        }
        if (flg & 8) != 0 {
            while p < limit_hdr && src[p] != 0 { p += 1 }
            if p >= limit_hdr { return compress_err() }
            p += 1
        }
        if (flg & 16) != 0 {
            while p < limit_hdr && src[p] != 0 { p += 1 }
            if p >= limit_hdr { return compress_err() }
            p += 1
        }
        if (flg & 2) != 0 {
            if p + 2 > limit_hdr { return compress_err() }
            p += 2
        }
        if p >= limit_hdr { return compress_err() }

        let dec = inflate_raw_into(src, p, limit_hdr - p, dst, total_out, dcap - total_out, ep)
        if dec < 0 { return compress_err() }
        let tr = ep[0]
        if tr + 8 > end { return compress_err() }

        let exp_crc = (src[tr] & 255)
            + ((src[tr + 1] & 255) << 8)
            + ((src[tr + 2] & 255) << 16)
            + ((src[tr + 3] & 255) << 24)
        let exp_sz = (src[tr + 4] & 255)
            + ((src[tr + 5] & 255) << 8)
            + ((src[tr + 6] & 255) << 16)
            + ((src[tr + 7] & 255) << 24)
        if (dec & 4294967295) != exp_sz { return compress_err() }
        if crc32(dst, total_out, dec) != exp_crc { return compress_err() }
        total_out += dec
        cur = tr + 8
    }
    return total_out
}


pub fn gzip_encode_stored(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int
) -> int {
    if n < 0 || off < 0 || off + n > len(src) { return -106 }
    mut blocks = 1
    if n > 0 { blocks = (n + 65534) / 65535 }
    let need = 18 + blocks * 5 + n
    if dst_off + need > len(dst) { return -106 }

    mut p = dst_off
    dst[p] = 31; dst[p + 1] = 139; dst[p + 2] = 8; dst[p + 3] = 0
    dst[p + 4] = 0; dst[p + 5] = 0; dst[p + 6] = 0; dst[p + 7] = 0
    dst[p + 8] = 0; dst[p + 9] = 255
    p += 10

    mut rem = n
    mut sp = off
    if rem == 0 {
        dst[p] = 1
        dst[p + 1] = 0; dst[p + 2] = 0
        dst[p + 3] = 255; dst[p + 4] = 255
        p += 5
    } else {
        while rem > 0 {
            mut chunk = rem
            if chunk > 65535 { chunk = 65535 }
            rem -= chunk
            if rem == 0 { dst[p] = 1 } else { dst[p] = 0 }
            dst[p + 1] = chunk & 255
            dst[p + 2] = (chunk >> 8) & 255
            let nlen = (chunk ^ 65535) & 65535
            dst[p + 3] = nlen & 255
            dst[p + 4] = (nlen >> 8) & 255
            p += 5
            buf_copy(dst, p, src, sp, chunk)
            p += chunk
            sp += chunk
        }
    }

    let crc = crc32(src, off, n)
    dst[p] = crc & 255
    dst[p + 1] = (crc >> 8) & 255
    dst[p + 2] = (crc >> 16) & 255
    dst[p + 3] = (crc >> 24) & 255
    let sz = n & 4294967295
    dst[p + 4] = sz & 255
    dst[p + 5] = (sz >> 8) & 255
    dst[p + 6] = (sz >> 16) & 255
    dst[p + 7] = (sz >> 24) & 255
    return (p + 8) - dst_off
}


pub fn gzip_encode(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int
) -> int {
    if n < 0 || off < 0 || off + n > len(src) { return -106 }
    if dst_off + 18 > len(dst) { return -106 }
    mut p = dst_off
    dst[p] = 31; dst[p + 1] = 139; dst[p + 2] = 8; dst[p + 3] = 0
    dst[p + 4] = 0; dst[p + 5] = 0; dst[p + 6] = 0; dst[p + 7] = 0
    dst[p + 8] = 0; dst[p + 9] = 255
    p += 10
    let dl = deflate_raw_encode(src, off, n, dst, p)
    if dl < 0 { return dl }
    p += dl
    if p + 8 > len(dst) { return -106 }
    let crc = crc32(src, off, n)
    dst[p] = crc & 255
    dst[p + 1] = (crc >> 8) & 255
    dst[p + 2] = (crc >> 16) & 255
    dst[p + 3] = (crc >> 24) & 255
    let sz = n & 4294967295
    dst[p + 4] = sz & 255
    dst[p + 5] = (sz >> 8) & 255
    dst[p + 6] = (sz >> 16) & 255
    dst[p + 7] = (sz >> 24) & 255
    return (p + 8) - dst_off
}

