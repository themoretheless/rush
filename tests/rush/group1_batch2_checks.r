testable use collections

// G1 Batch 2 checks (#259, #266-#270, #272-#274). Returns 1337 on success.

fn fields_agree(row: str) -> int {
    let fields = csv_fields(row)
    if fields.len() != csv_field_count(row) { return 0 }
    for i in 0..fields.len() { if fields.get(i) != csv_get_field(row, i) { return 0 } }
    return 1
}

fn parts_agree(row: str) -> int {
    let parts = str_split(row, "--")
    if parts.len() != str_split_count(row, "--") { return 0 }
    for i in 0..parts.len() { if parts.get(i) != str_split_get(row, "--", i) { return 0 } }
    return 1
}

fn tq(s: str) -> str {
    let n = len(s)
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        if b[i] == 39 { b[i] = 34 }
        i += 1
    }
    return str_from_u8(b, 0, n)
}

fn test_swisstable_h2() -> int {
    mut m = map_new("", 0)
    mut s = set_new(0)
    mut i = 0
    while i < 320 {
        mut bb = bytes_buf_new()
        bytes_buf_push_str(bb, "k_")
        bytes_buf_push_int(bb, i)
        let k = bytes_buf_to_str(bb)
        if m.insert(k, i * 3 + 1) != 1 { return 1 }
        if s.insert(i) != 1 { return 2 }
        i += 1
    }
    if m.len != 320 || s.len != 320 { return 3 }
    // Verify overwrite, delete (tombstone), re-insert, and iterator count.
    i = 0
    while i < 320 {
        mut bb = bytes_buf_new()
        bytes_buf_push_str(bb, "k_")
        bytes_buf_push_int(bb, i)
        let k = bytes_buf_to_str(bb)
        if m.get(k) != i * 3 + 1 { return 4 }
        if s.contains(i) != 1 { return 5 }
        if (i % 2) == 0 {
            if m.remove(k) != 1 { return 6 }
            if s.remove(i) != 1 { return 7 }
        } else {
            if m.insert(k, i + 1000) != 0 { return 8 }
        }
        i += 1
    }
    if m.len != 160 || s.len != 160 { return 9 }
    // Verify H2 control bytes are in 128..255 for all live slots.
    mut live = 0
    i = 0
    while i < m.cap {
        let st = m.states[i]
        if st >= 128 { live += 1 }
        else if st != 0 && st != 2 { return 10 }
        i += 1
    }
    if live != 160 { return 11 }
    mut it = m.iter()
    mut ic = 0
    while it.has_next() != 0 {
        let _e = it.next()
        ic += 1
    }
    if ic != 160 { return 12 }
    mut sit = s.iter()
    mut sic = 0
    while sit.has_next() != 0 {
        let _v = sit.next()
        sic += 1
    }
    if sic != 160 { return 13 }
    return 0
}

fn buf_of(s: str) -> u8_buf {
    let n = len(s)
    mut b = u8_buf(n)
    if n > 0 { u8_write_str(b, 0, s) }
    return b
}

fn test_base64() -> int {
    let b0 = buf_of("")
    let b1 = buf_of("f")
    let b2 = buf_of("fo")
    let b3 = buf_of("foo")
    let b6 = buf_of("foobar")
    if base64_encode(b0, 0, 0) != "" { return 20 }
    if base64_encode(b1, 0, 1) != "Zg==" { return 21 }
    if base64_encode(b2, 0, 2) != "Zm8=" { return 22 }
    if base64_encode(b3, 0, 3) != "Zm9v" { return 23 }
    if base64_encode(b6, 0, 6) != "Zm9vYmFy" { return 24 }

    mut dst = u8_buf(32)
    if base64_decode("Zm9vYmFy", dst, 0) != 6 || str_from_u8(dst, 0, 6) != "foobar" { return 25 }
    if base64_decode("Zg==", dst, 0) != 1 || dst[0] != 102 { return 26 }
    if base64_decode("Zm8=", dst, 0) != 2 || str_from_u8(dst, 0, 2) != "fo" { return 27 }
    if base64_decode("abc", dst, 0) != -1 { return 28 }
    if base64_decode("$$==", dst, 0) != -1 { return 29 }

    // URL-safe bytes producing '-' and '_' instead of '+' and '/'.
    mut ub = u8_buf(3)
    ub[0] = 0xFB; ub[1] = 0xFF; ub[2] = 0xBF
    let ue = base64url_encode(ub, 0, 3)
    if ue != "-_-_" { return 30 }
    if base64url_decode(ue, dst, 0) != 3 || dst[0] != 0xFB || dst[1] != 0xFF || dst[2] != 0xBF { return 31 }
    if base64url_decode("Zm9vYmFy", dst, 0) != 6 { return 32 }
    if base64url_decode("a", dst, 0) != -1 { return 33 }
    return 0
}

fn test_hex() -> int {
    mut b = u8_buf(4)
    b[0] = 0x00; b[1] = 0x0F; b[2] = 0xA5; b[3] = 0xFF
    if hex_encode(b, 0, 4) != "000fa5ff" { return 40 }
    if hex_encode_upper(b, 0, 4) != "000FA5FF" { return 41 }
    mut dst = u8_buf(8)
    if hex_decode("000fA5ff", dst, 0) != 4 { return 42 }
    if dst[0] != 0 || dst[1] != 0x0F || dst[2] != 0xA5 || dst[3] != 0xFF { return 43 }
    if hex_decode("abc", dst, 0) != -1 { return 44 }
    if hex_decode("zzzz", dst, 0) != -1 { return 45 }
    return 0
}

fn test_rng() -> int {
    mut r1 = rng_seed(0)
    mut r2 = rng_seed(0)
    mut r3 = rng_seed(42)
    let a1 = rng_next_u64(r1)
    let a2 = rng_next_u64(r2)
    let a3 = rng_next_u64(r3)
    if a1 != a2 { return 50 }
    if a1 == a3 { return 51 }

    mut i = 0
    while i < 100 {
        let v = rng_range(r1, -5, 10)
        if v < -5 || v >= 10 { return 52 }
        let f = rng_next_f64(r1)
        if f < 0.0 || f >= 1.0 { return 53 }
        i += 1
    }

    mut arr = i64_buf[0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
    rng_shuffle_i64(r3, arr, 10)
    mut sum = 0
    i = 0
    while i < 10 { sum += arr[i]; i += 1 }
    if sum != 45 { return 54 }
    return 0
}

fn test_path() -> int {
    if path_is_abs("/usr/bin") != 1 || path_is_abs("usr/bin") != 0 { return 60 }
    if path_join("/usr/local", "bin") != "/usr/local/bin" { return 61 }
    if path_join("/usr/local/", "bin") != "/usr/local/bin" { return 62 }
    if path_join("/a/b", "/c") != "/c" { return 63 }
    if path_dirname("/a/b/c.r") != "/a/b" || path_dirname("c.r") != "." || path_dirname("/") != "/" { return 64 }
    if path_basename("/a/b/c.r") != "c.r" || path_basename("/a/b/") != "b" || path_basename("/") != "/" { return 65 }
    if path_extension("/a/foo.tar.gz") != "gz" || path_extension(".gitignore") != "" { return 66 }
    if path_stem("/a/foo.tar.gz") != "foo.tar" || path_stem(".gitignore") != ".gitignore" { return 67 }
    if path_normalize("/a/b/../c//./d") != "/a/c/d" { return 68 }
    if path_normalize("../../a/./b/..") != "../../a" { return 69 }
    if path_normalize("/") != "/" || path_normalize("") != "." { return 70 }
    return 0
}

fn test_str_fmt_csv_cli_url() -> int {
    if str_replace("a-b-c", "-", "::") != "a::b::c" { return 80 }
    if str_split_count("one,two,three", ",") != 3 { return 81 }
    if str_split_get("one,two,three", ",", 1) != "two" || str_split_get("one,two", ",", 5) != "" { return 82 }
    if str_pad_left("7", 4, 48) != "0007" || str_pad_right("hi", 5, 46) != "hi..." { return 83 }
    if str_format_hex(0) != "0x0" || str_format_hex(255) != "0xff" || str_format_hex(-1) != "0xffffffffffffffff" { return 84 }

    // RFC 4180 CSV
    if csv_escape_field("plain") != "plain" { return 90 }
    if csv_escape_field("a,b") != tq("'a,b'") { return 91 }
    if csv_escape_field(tq("a'b")) != tq("'a''b'") { return 92 }
    let line = tq("id,'a,b','say ''hi''',")
    if csv_field_count(line) != 4 { return 93 }
    if csv_get_field(line, 0) != "id" { return 94 }
    if csv_get_field(line, 1) != "a,b" { return 95 }
    if csv_get_field(line, 2) != tq("say 'hi'") { return 96 }
    if csv_get_field(line, 3) != "" || csv_get_field(line, 4) != "" { return 97 }
    // All at once gives what one at a time gives
    if !fields_agree(line) || !fields_agree("") || !fields_agree(",") || !fields_agree("a") { return 98 }
    if !fields_agree(tq("'x''y'z,'open")) || !fields_agree("1,2,,3") { return 99 }
    if !parts_agree("") || !parts_agree("a") || !parts_agree("a--b") { return 85 }
    if !parts_agree("--") || !parts_agree("a----b--") || !parts_agree("-") { return 86 }

    // CLI flag helpers
    if cli_is_flag("--port=8080") != 1 || cli_is_flag("-v") != 1 { return 100 }
    if cli_is_flag("-") != 0 || cli_is_flag("--") != 0 || cli_is_flag("file.r") != 0 { return 101 }
    if cli_flag_name("--port=8080") != "port" || cli_flag_name("-v") != "v" { return 102 }
    if cli_flag_val("--port=8080") != "8080" || cli_flag_val("--verbose") != "" { return 103 }

    // RFC 3986 URL encode/decode
    let enc = url_encode("hello world/a?b=1&~")
    if enc != "hello%20world%2Fa%3Fb%3D1%26~" { return 110 }
    mut ok = i64_buf(1)
    let dec = url_decode(enc, ok)
    if ok[0] != 1 || dec != "hello world/a?b=1&~" { return 111 }
    let _bad = url_decode("bad%ZZ", ok)
    if ok[0] != 0 { return 112 }
    // RFC 3986: `+` is itself. The `encoding` package reads form data instead.
    if url_decode("a+b%2B%00", ok) != "a+b+" + url_decode("%00", ok) || ok[0] != 1 { return 113 }
    let _cut = url_decode("a%4", ok)
    if ok[0] != 0 { return 114 }
    let _bad2 = url_decode("trunc%2", ok)
    if ok[0] != 0 { return 113 }
    return 0
}

fn run_all() -> int {
    mut rc = test_swisstable_h2()
    if rc != 0 { return rc }
    rc = test_base64()
    if rc != 0 { return rc }
    rc = test_hex()
    if rc != 0 { return rc }
    rc = test_rng()
    if rc != 0 { return rc }
    rc = test_path()
    if rc != 0 { return rc }
    rc = test_str_fmt_csv_cli_url()
    if rc != 0 { return rc }
    rc = test_bytes_buf_edits()
    if rc != 0 { return rc }
    return 1337
}

fn test_bytes_buf_edits() -> int {
    mut b = bytes_buf_new()
    bytes_buf_push_str(b, "0123456789")
    if bytes_buf_shift_left(b, 3) != 0 || bytes_buf_to_str(b) != "3456789" { return 201 }
    if bytes_buf_shift_left(b, 0) != 0 || bytes_buf_shift_left(b, -4) != 0 || bytes_buf_len(b) != 7 { return 202 }
    // The bytes behind the length are old ones until zeros take their place
    if bytes_buf_set_len(b, 2) != 0 || bytes_buf_push_zeros(b, 11) != 0 || bytes_buf_len(b) != 13 { return 203 }
    let d = bytes_buf_data(b)
    if d[0] != 51 || d[1] != 52 { return 204 }
    for i in irange(2, 13) { if d[i] != 0 { return 205 } }
    if bytes_buf_push_zeros(b, 500) != 0 || bytes_buf_len(b) != 513 || bytes_buf_data(b)[512] != 0 { return 206 }
    if bytes_buf_push_zeros(b, -1) != -1 || bytes_buf_set_len(b, -1) != -1 { return 207 }
    if bytes_buf_set_len(b, bytes_buf_cap(b) + 1) != -1 || bytes_buf_len(b) != 513 { return 208 }
    if bytes_buf_shift_left(b, 513) != 0 || bytes_buf_len(b) != 0 || bytes_buf_shift_left(b, 1) != 0 { return 209 }
    return 0
}

run_all()
