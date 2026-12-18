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
    return 0
}

run_tests()
