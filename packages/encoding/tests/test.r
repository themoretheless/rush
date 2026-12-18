// Unit tests for encoding (Base64 & RFC 3986 URL encode/decode)

fn run_tests() -> int {
    if base64_encode("foobar") != "Zm9vYmFy" { return 1 }
    if base64_encode("a") != "YQ==" { return 2 }

    let enc = url_encode("rush lang + 100%")
    if enc != "rush%20lang%20%2B%20100%25" { return 3 }
    if url_decode(enc) != "rush lang + 100%" { return 4 }
    if url_decode("a+b%2Fc") != "a b/c" { return 5 }
    return 0
}

run_tests()
