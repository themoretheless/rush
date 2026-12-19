// CRC-32 (IEEE 802.3) & Adler-32 (RFC 1950)

pub fn crc32(src: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return 0 }
    return u8_crc32(src, off, n, 0)
}

pub fn adler32(src: u8_buf, off: int, n: int) -> int {
    mut a = 1
    mut b = 0
    mut i = 0
    while i < n {
        mut chunk_end = i + 5552
        if chunk_end > n { chunk_end = n }
        while i < chunk_end {
            a += src[off + i] & 255
            b += a
            i += 1
        }
        a = a % 65521
        b = b % 65521
    }
    return ((b << 16) + a) & 4294967295
}

