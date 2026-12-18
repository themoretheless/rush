// Unit tests for crypto (SHA-256, MD5, CRC-32, Adler-32)

fn run_tests() -> int {
    if sha256_str("") != "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" { return 1 }
    if sha256_str("abc") != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" { return 2 }
    if md5_str("") != "d41d8cd98f00b204e9800998ecf8427e" { return 3 }
    if md5_str("abc") != "900150983cd24fb0d6963f7d28e17f72" { return 4 }

    mut b1 = u8_buf(16)
    let _w1 = u8_write_str(b1, 0, "123456789")
    if crc32(b1, 0, 9) != 3421780262 { return 5 } // 0xCBF43926

    mut b2 = u8_buf(16)
    let _w2 = u8_write_str(b2, 0, "Wikipedia")
    if adler32(b2, 0, 9) != 300286872 { return 6 } // 0x11E60398
    return 0
}

run_tests()
