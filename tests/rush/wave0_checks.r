use collections

// Wave 0 Batch 1 checks: buffer safety (#146), BytesBuf (#256), RFC 3629 UTF-8 (#258).
// Returns 1337 on success, unique negative/small code on failure.

fn test_buffer_safety() -> int {
    // Negative and oversized buffer lengths return empty buffer safely.
    if len(u8_buf(-1)) != 0 { return 1 }
    if len(i64_buf(-7)) != 0 { return 2 }
    if len(i64_buf(999999999999)) != 0 { return 3 }

    // buf_copy bounds & element-size mismatch guards.
    mut a = u8_buf(8)
    mut b = u8_buf(8)
    mut ib = i64_buf(4)
    if buf_copy(a, -1, b, 0, 1) != -1 { return 4 }
    if buf_copy(a, 0, b, -1, 1) != -1 { return 5 }
    if buf_copy(a, 0, b, 0, -1) != -1 { return 6 }
    if buf_copy(a, 6, b, 0, 4) != -1 { return 7 }
    if buf_copy(a, 0, b, 6, 4) != -1 { return 8 }
    if buf_copy(a, 0, ib, 0, 1) != -1 { return 9 }

    // Typed view negative offset & overflow count guards.
    if len(u8_as_i64(a, -1, 1)) != 0 { return 10 }
    if len(u8_as_i64(a, 0, 1000000000)) != 0 { return 11 }
    if len(u8_as_f64(a, 4, 1)) != 0 { return 12 }
    if len(u8_as_f32(a, 6, 1)) != 0 { return 13 }
    return 0
}

fn test_bytes_buf() -> int {
    mut bb = bytes_buf_new()
    if bytes_buf_is_empty(bb) != 1 || bytes_buf_len(bb) != 0 { return 20 }
    if bytes_buf_reserve(bb, -5) != -1 { return 21 }

    // Growth across multiple doublings + string/byte appends.
    if bytes_buf_push_str(bb, "hello ") != 0 { return 22 }
    if bytes_buf_push_str(bb, "world! ") != 0 { return 23 }
    if bytes_buf_push_int(bb, 0) != 0 { return 24 }
    if bytes_buf_push_u8(bb, 44) != 0 { return 25 }
    if bytes_buf_push_int(bb, -123456) != 0 { return 26 }
    if bytes_buf_push_u8(bb, 44) != 0 { return 27 }
    let min_i64 = -9223372036854775807 - 1
    if bytes_buf_push_int(bb, min_i64) != 0 { return 28 }
    let s = bytes_buf_to_str(bb)
    if s != "hello world! 0,-123456,-9223372036854775808" { return 29 }

    // Force geometric growth past 64 -> 128 -> 256.
    mut i = 0
    while i < 120 {
        if bytes_buf_push_u8(bb, 65 + (i % 26)) != 0 { return 30 }
        i += 1
    }
    if bytes_buf_cap(bb) < bytes_buf_len(bb) { return 31 }
    let copy_u8 = bytes_buf_to_u8(bb)
    if len(copy_u8) != bytes_buf_len(bb) { return 32 }

    // Push slice + bounds check.
    mut src = u8_buf(4)
    src[0] = 1
    src[1] = 2
    src[2] = 3
    src[3] = 4
    bytes_buf_clear(bb)
    if bytes_buf_len(bb) != 0 { return 33 }
    if bytes_buf_push_bytes(bb, src, 2, 3) != -1 { return 34 }
    if bytes_buf_push_bytes(bb, src, 1, 2) != 0 { return 35 }
    if bytes_buf_push_u16_le(bb, 0x1234) != 0 { return 36 }
    if bytes_buf_push_u32_le(bb, 0x04030201) != 0 { return 37 }
    if bytes_buf_push_u32_be(bb, 0x01020304) != 0 { return 38 }
    if bytes_buf_push_u64_le(bb, 0x0807060504030201) != 0 { return 39 }
    let enc = bytes_buf_to_u8(bb)
    if len(enc) != 20 { return 40 }
    if enc[0] != 2 || enc[1] != 3 { return 41 }
    if enc[2] != 0x34 || enc[3] != 0x12 { return 42 }
    if enc[4] != 0x01 || enc[7] != 0x04 { return 43 }
    if enc[8] != 0x01 || enc[11] != 0x04 { return 44 }
    if enc[12] != 0x01 || enc[19] != 0x08 { return 45 }
    return 0
}

fn test_utf8() -> int {
    // ASCII + Cyrillic (2B) + Euro/CJK (3B).
    let s = "AПривет€世界"
    if utf8_valid_str(s) != 1 { return 50 }
    if utf8_char_count(s) != 10 { return 51 }
    if utf8_slice_chars(s, 1, 7) != "Привет" { return 52 }
    if utf8_slice_chars(s, 7, 10) != "€世界" { return 53 }
    if utf8_slice_chars(s, 5, 2) != "" { return 54 }

    // 4-byte emoji U+1F600 round-trip + char boundary checks.
    mut eb = u8_buf(8)
    let ew = utf8_encode_cp(128512, eb, 0)
    if ew != 4 { return 55 }
    if eb[0] != 240 || eb[1] != 159 || eb[2] != 152 || eb[3] != 128 { return 56 }
    mut step = i64_buf(1)
    let cp = utf8_decode_at(eb, 0, 4, step)
    if cp != 128512 || step[0] != 4 { return 57 }
    if utf8_valid_bytes(eb, 0, 4) != 1 { return 58 }
    if utf8_char_count_bytes(eb, 0, 4) != 1 { return 59 }
    if utf8_is_char_boundary(eb, 0, 4, 0) != 1 { return 60 }
    if utf8_is_char_boundary(eb, 0, 4, 1) != 0 { return 61 }
    if utf8_is_char_boundary(eb, 0, 4, 4) != 1 { return 62 }

    // Invalid UTF-8 sequences must be rejected.
    mut bad = u8_buf(4)
    // Overlong 2-byte: C0 AF
    bad[0] = 0xC0; bad[1] = 0xAF
    if utf8_valid_bytes(bad, 0, 2) != 0 { return 63 }
    // Overlong 3-byte: E0 80 AF
    bad[0] = 0xE0; bad[1] = 0x80; bad[2] = 0xAF
    if utf8_valid_bytes(bad, 0, 3) != 0 { return 64 }
    // UTF-16 surrogate: ED A0 80
    bad[0] = 0xED; bad[1] = 0xA0; bad[2] = 0x80
    if utf8_valid_bytes(bad, 0, 3) != 0 { return 65 }
    // Above U+10FFFF: F4 90 80 80
    bad[0] = 0xF4; bad[1] = 0x90; bad[2] = 0x80; bad[3] = 0x80
    if utf8_valid_bytes(bad, 0, 4) != 0 { return 66 }
    // Truncated 3-byte: E2 82
    bad[0] = 0xE2; bad[1] = 0x82
    if utf8_valid_bytes(bad, 0, 2) != 0 { return 67 }
    // Stray continuation: 80
    bad[0] = 0x80
    if utf8_valid_bytes(bad, 0, 1) != 0 { return 68 }
    if utf8_char_count_bytes(bad, 0, 1) != -1 { return 69 }

    // Invalid encode codepoints rejected.
    if utf8_encode_cp(-1, eb, 0) != -1 { return 70 }
    if utf8_encode_cp(0xD800, eb, 0) != -1 { return 71 }
    if utf8_encode_cp(0x110000, eb, 0) != -1 { return 72 }
    if utf8_encode_cp(128512, eb, 6) != -1 { return 73 }
    return 0
}

fn run_all() -> int {
    mut rc = test_buffer_safety()
    if rc != 0 { return rc }
    rc = test_bytes_buf()
    if rc != 0 { return rc }
    rc = test_utf8()
    if rc != 0 { return rc }
    return 1337
}

run_all()
