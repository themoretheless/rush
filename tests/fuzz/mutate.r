// Shared by the files of tests/fuzz: damaged copies of a few good inputs.
// make test-parsers puts a package, this file and tests/fuzz/PACKAGE.r into
// one program. A parser may accept or reject what it gets; it has to come
// back, stay inside its buffers and keep the promises its file checks.

struct Mutator { seed: int, data: u8_buf, len: int, alphabet: u8_buf }

// Seeds are written with ' for a double quote, ~ for a backslash and ^ for a
// line end, which a string literal would not turn into one byte
fn fuzz_bytes(s: str) -> u8_buf {
    mut b = u8_buf(len(s))
    for i in irange(0, len(s)) {
        mut c = s[i]
        if c == 39 { c = 34 } else if c == 126 { c = 92 } else if c == 94 { c = 10 }
        b[i] = c
    }
    return b
}

fn fuzz_hex(s: str) -> u8_buf {
    mut b = u8_buf(len(s) / 2)
    for i in irange(0, len(s)) {
        mut d = s[i] - 48
        if d > 9 { d -= 39 }
        b[i / 2] = b[i / 2] * 16 + d
    }
    return b
}

fn mutator(alphabet: str) -> Mutator {
    return Mutator { seed: 1, data: u8_buf(65536), len: 0, alphabet: fuzz_bytes(alphabet) }
}

fn fuzz_rnd(mut m: Mutator, n: int) -> int {
    m.seed = (m.seed * 1103515245 + 12345) & 0x7FFFFFFFFFFF
    return (m.seed >> 16) % n
}

// Move everything from position p on by d bytes
fn fuzz_shift(mut m: Mutator, p: int, d: int) -> int {
    if m.len + d > len(m.data) { return 0 }
    mut tail = u8_buf(m.len - p + 1)
    buf_copy(tail, 0, m.data, p, m.len - p)
    if d < 0 {
        buf_copy(m.data, p, tail, 0 - d, m.len - p + d)
    } else {
        buf_copy(m.data, p + d, tail, 0, m.len - p)
    }
    m.len += d
    return 1
}

// A copy of src with one to six bytes changed, added, removed or repeated,
// or with its end cut off -> its length
fn mutate(mut m: Mutator, src: u8_buf) -> int {
    buf_copy(m.data, 0, src, 0, len(src))
    m.len = len(src)
    mut left = 1
    if fuzz_rnd(m, 2) == 0 { left = 1 + fuzz_rnd(m, 6) }
    while left > 0 {
        left -= 1
        let kind = fuzz_rnd(m, 9)
        let p = fuzz_rnd(m, m.len + 1)
        mut c = fuzz_rnd(m, 256)
        if fuzz_rnd(m, 5) != 0 { c = m.alphabet[fuzz_rnd(m, len(m.alphabet))] }
        if kind < 3 && p < m.len {
            m.data[p] = c
        } else if kind < 5 {
            if fuzz_shift(m, p, 1) != 0 { m.data[p] = c }
        } else if kind < 7 && p < m.len {
            fuzz_shift(m, p, -1)
        } else if kind == 7 {
            mut n = 1 + fuzz_rnd(m, 40)
            if n > len(src) { n = len(src) }
            if fuzz_shift(m, p, n) != 0 { buf_copy(m.data, p, src, 0, n) }
        } else if kind == 8 && fuzz_rnd(m, 3) == 0 {
            m.len = p
        }
    }
    return m.len
}
