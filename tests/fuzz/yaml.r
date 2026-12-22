fn yaml_seed(i: int) -> u8_buf {
    if i == 0 { return fuzz_bytes("a: 1^b:^  - x^  - y: 2^    z: 'q~n'^c: {d: [1, 2], e: null}^---^f: |^  line^  two^g: >-^  fold^") }
    if i == 1 { return fuzz_bytes("- &a [1,2]^- *a^- !!str x^") }
    return fuzz_bytes("k: 'a~u00e9'^# c^l: 0x1F^m: .inf^")
}

// What stands in the buffer behind a document has no say in it
fn fuzz_yaml() -> int {
    mut m = mutator(":-?[]{}&*!|>'%@`#, ^~0a")
    mut one = yaml_tape_new(4096, 4096, 65536, 64)
    mut two = yaml_tape_new(4096, 4096, 65536, 64)
    mut good = 0
    for i in irange(0, 30000) {
        let n = mutate(m, yaml_seed(i % 3))
        mut exact = u8_buf(n)
        buf_copy(exact, 0, m.data, 0, n)
        let rc = yaml_parse_tape(m.data, 0, n, one)
        assert(yaml_parse_tape(exact, 0, n, two) == rc, "bytes behind the document change the answer")
        if rc == 0 {
            good += 1
            assert(yaml_tape_len(one) == yaml_tape_len(two), "bytes behind the document change its shape")
        }
    }
    return good
}
assert(fuzz_yaml() > 1000, "hardly any document was accepted")
0
