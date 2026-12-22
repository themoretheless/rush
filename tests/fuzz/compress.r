fn fuzz_inflate_hex(stream: str) -> int {
    let src = fuzz_hex(stream)
    mut dst = u8_buf(65536)
    return inflate_raw(src, 0, len(src), dst, 65536)
}

fn fuzz_compress() -> int {
    // Codes that leave some bit patterns without a meaning: zlib rejects them
    assert(fuzz_inflate_hex("edc2010900000002a0adf57f443b020cd134000000000000000000706f") < 0, "an incomplete set of codes is accepted")
    mut m = mutator("^ 0aZ")
    mut plain = u8_buf(3000)
    mut packed = u8_buf(8192)
    mut back = u8_buf(8192)
    mut good = 0
    for i in irange(0, 1500) {
        // Noise, long runs, a small alphabet
        let n = fuzz_rnd(m, 3000)
        let kind = i % 3
        for k in irange(0, n) {
            if kind == 0 { plain[k] = fuzz_rnd(m, 256) } else if kind == 1 { plain[k] = k / 50 } else { plain[k] = 97 + fuzz_rnd(m, 3) }
        }
        let c = deflate_raw_encode(plain, 0, n, packed, 0)
        assert(c > 0, "no room for a stream")
        assert(inflate_raw(packed, 0, c, back, 8192) == n, "a stream comes back with another length")
        for k in irange(0, n) { assert(back[k] == plain[k], "a stream comes back changed") }
        mut stream = u8_buf(c)
        buf_copy(stream, 0, packed, 0, c)
        for j in irange(0, 8) {
            let size = mutate(m, stream)
            let r = inflate_raw(m.data, 0, size, back, 5000)
            assert(r <= 5000, "more output than allowed")
            if r >= 0 { good += 1 }
        }
    }
    return good
}
assert(fuzz_compress() > 1000, "hardly any damaged stream was accepted")
0
