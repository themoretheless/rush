// Public token ABI in numeric order. Keep this fixture independent of the
// compiler's spelling tables. Kind 39 is reserved for newlines, which the
// lexer records as a bit on the next token.
fn check_tokens() -> int {
    let text = "fn async await spawn let mut readonly if else while for in return break true false struct enum match region ( ) { } [ ] , ; : + - * / % = == != < <= > >= && || ! += -= *= /= | => -> . & ^ << >> %= scope ? impl trait dyn type continue loop .. ..= ~ &= |= ^= <<= >>= as is"
    mut src = u8_buf(512)
    let n = u8_write_str(src, 0, text)
    mut out = i64_buf(76)
    if io_tokens(src, n, out) != 76 { return -1 }
    mut word = u8_buf(16)
    mut pair = i64_buf(2)
    mut start = 0
    for i in 0..75 {
        mut kind = i + 10
        if kind >= 39 { kind += 1 }
        mut size = 0
        while start + size < n && src[start + size] != 32 {
            word[size] = src[start + size]
            size += 1
        }
        let tok = (size << 8) + kind
        if out[i] != (start << 32) + tok { return -kind }
        // End exactly at each token, including prefixes of longer operators.
        if io_tokens(word, size, pair) != 2 || pair[0] != tok || pair[1] != (size << 32) { return -kind }
        if word[0] >= 97 && word[0] <= 122 {
            word[size] = 95
            if io_tokens(word, size + 1, pair) != 2 || pair[0] != ((size + 1) << 8) + 3 { return -kind }
        }
        start += size + 1
    }
    if start != n + 1 || out[75] != (n << 32) { return -2 }
    // Comment bytes may include NUL. Newlines inside comments and after
    // shebangs mark the following token, including EOF.
    let lines = u8_buf[35,33,0,10,9,47,42,0,10,42,47,13,105,102,47,47,0,10]
    if io_tokens(lines, 18, out) != 2 || out[0] != (12 << 32) + 657 || out[1] != (18 << 32) + 128 { return -4 }
    let flat = u8_buf[32,47,42,42,47,9,105,102,47,47,0]
    if io_tokens(flat, 11, out) != 2 || out[0] != (6 << 32) + 529 || out[1] != (11 << 32) { return -5 }
    // An invalid binary digit after valid ones still rejects the whole input.
    out[0] = 42
    if io_tokens(u8_buf[48,98,49,50], 4, out) != -1 || out[0] != 42 { return -3 }
    if io_tokens(u8_buf[47,42,0,42], 4, out) != -1 || out[0] != 42 { return -6 }
    if io_tokens(u8_buf[1], 1, out) != -1 || out[0] != 42 { return -7 }
    // Test the full raw span, including escapes and NUL inside quotes.
    let quoted = u8_buf[34,97,92,34,10,0,34]
    if io_tokens(quoted, 7, out) != 2 || out[0] != (1 << 32) + (5 << 8) + 4 || out[1] != (7 << 32) { return -8 }
    out[0] = 42
    if io_tokens(quoted, 3, out) != -1 || out[0] != 42 { return -9 }
    mut number = u8_buf(64)
    number[0] = 49
    number[1] = 46
    for i in 2..64 { number[i] = 48 }
    if io_tokens(number, 63, out) != 2 || out[0] != (63 << 8) + 2 || out[1] != (63 << 32) { return -10 }
    out[0] = 42
    if io_tokens(number, 64, out) != -1 || out[0] != 42 { return -11 }
    return 75
}

check_tokens()
