// Unit tests for compress (deflate, gzip, stored & LZ77 + Fixed Huffman, error checks)

fn run_tests() -> int {
    let msg = "hello rush compression world! hello rush compression world!"
    let n = len(msg)
    mut src = u8_buf(128)
    let _w = u8_write_str(src, 0, msg)

    mut gz = u8_buf(256)
    let gl = gzip_encode(src, 0, n, gz, 0)
    if gl <= 0 { return 1 }
    mut out = u8_buf(256)
    let dl = gzip_decode(gz, 0, gl, out, 256)
    if dl != n || u8_eq(out, 0, dl, msg) == 0 { return 2 }

    // Stored gzip block
    mut gs = u8_buf(256)
    let gsl = gzip_encode_stored(src, 0, n, gs, 0)
    if gsl <= 0 { return 3 }
    let dsl = gzip_decode(gs, 0, gsl, out, 256)
    if dsl != n || u8_eq(out, 0, dsl, msg) == 0 { return 4 }

    // Corrupted CRC check
    gz[gl - 8] = gz[gl - 8] ^ 1
    if gzip_decode(gz, 0, gl, out, 256) != compress_err() { return 5 }

    // Zlib deflate roundtrip
    mut df = u8_buf(256)
    let dfl = deflate_encode(src, 0, n, df, 0)
    if dfl <= 0 { return 6 }
    let ddl = deflate_decode(df, 0, dfl, out, 256)
    if ddl != n || u8_eq(out, 0, ddl, msg) == 0 { return 7 }

    // Corrupted zlib Adler-32 check
    df[dfl - 1] = df[dfl - 1] ^ 1
    if deflate_decode(df, 0, dfl, out, 256) != compress_err() { return 8 }

    // Zip-bomb / max_out guard on 8192 zero bytes
    mut zeros = u8_buf(8192)
    mut bomb = u8_buf(1024)
    let bl = gzip_encode(zeros, 0, 8192, bomb, 0)
    if bl <= 0 || bl >= 1024 { return 9 }
    mut small = u8_buf(512)
    if gzip_decode(bomb, 0, bl, small, 512) != compress_err() { return 10 }
    mut big = u8_buf(8192)
    if gzip_decode(bomb, 0, bl, big, 8192) != 8192 { return 11 }

    // Negative max_out and truncated streams rejected
    if gzip_decode(bomb, 0, bl, big, -1) != compress_err() { return 12 }
    if deflate_decode(df, 0, dfl, out, -1) != compress_err() { return 13 }
    if inflate_raw(df, 0, dfl, out, -1) != compress_err() { return 14 }
    if gzip_decode(bomb, 0, bl - 4, big, 8192) != compress_err() { return 15 }
    if deflate_decode(df, 0, dfl - 3, out, 256) != compress_err() { return 16 }
    return 0
}

run_tests()
