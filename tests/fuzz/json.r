fn json_seed(i: int) -> u8_buf {
    if i == 0 { return fuzz_bytes("{'a':1,'b':[true,false,null,-1.5e10,'x~u00e9~n~ud83d~ude00'],'c':{'d':' '}}") }
    if i == 1 { return fuzz_bytes("[0,-0,1e5,1E+5,1.0,0.1e-3,123456789012345678901234567890]") }
    if i == 2 { return fuzz_bytes("'~'~~~/~b~f~n~r~t'") }
    if i == 3 { return fuzz_bytes("[[[[[[1]]]]]]") }
    if i == 4 { return fuzz_bytes("-9223372036854775808") }
    return fuzz_bytes("{'a':{'b':{'c':[1,{'d':2}]}}}")
}

// A document is one exactly when a list of it twice is, with the same shape
fn fuzz_json() -> int {
    mut m = mutator("{}[]:,'~0123456789eE+-. ^truefalsn/ub")
    mut one = json_tape_new(4096, 4096, 65536, 64)
    mut two = json_tape_new(8192, 8192, 131072, 65)
    mut good = 0
    for i in irange(0, 30000) {
        let n = mutate(m, json_seed(i % 6))
        let rc = json_parse_tape(m.data, 0, n, one)
        mut pair = u8_buf(2 * n + 3)
        pair[0] = 91
        buf_copy(pair, 1, m.data, 0, n)
        pair[n + 1] = 44
        buf_copy(pair, n + 2, m.data, 0, n)
        pair[2 * n + 2] = 93
        let rc2 = json_parse_tape(pair, 0, 2 * n + 3, two)
        if rc == 0 {
            good += 1
            assert(rc2 == 0, "a document is rejected inside a list")
            assert(json_tape_len(two) == 2 * json_tape_len(one) + 2, "a document has another shape inside a list")
            for k in irange(0, json_tape_len(one)) {
                assert(json_tape_kind(one, k) == json_tape_kind(two, k + 1), "a value has another kind inside a list")
            }
        }
    }
    return good
}
assert(fuzz_json() > 1000, "hardly any document was accepted")
0
