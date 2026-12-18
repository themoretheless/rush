// CRC-32 (IEEE 802.3) & Adler-32 (RFC 1950)

pub fn crc32(src: u8_buf, off: int, n: int) -> int {
    mut crc = 4294967295
    mut i = 0
    while i < n {
        crc = (crc ^ (src[off + i] & 255)) & 4294967295
        mut b = 0
        while b < 8 {
            if (crc & 1) != 0 {
                crc = ((crc >> 1) & 2147483647) ^ 3988292384
            } else {
                crc = (crc >> 1) & 2147483647
            }
            b += 1
        }
        i += 1
    }
    return (crc ^ 4294967295) & 4294967295
}

pub fn adler32(src: u8_buf, off: int, n: int) -> int {
    mut a = 1
    mut b = 0
    mut i = 0
    while i < n {
        a = (a + (src[off + i] & 255)) % 65521
        b = (b + a) % 65521
        i += 1
    }
    return ((b << 16) + a) & 4294967295
}

