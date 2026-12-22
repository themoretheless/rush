// u8_gram_add: windows of three bytes with masks and common prefixes, and of two
let n = 65536
mut b = u8_buf(n)
for i in irange(0, n) { b[i] = 97 + (i * i >> 7) % 11 }
let slots = 4096
mut keys = i64_buf(slots)
mut counts = i64_buf(slots)
mut state = i64_buf(slots * 3)
mut r = 0
for i in irange(0, 20) {
    buf_fill(keys, 0)
    buf_fill(counts, 0)
    buf_fill(state, 0)
    for k in irange(0, n / 64) { r += u8_gram_add(b, k * 64, k * 64 + 64, 3, 1 << (k & 31), keys, counts, state) }
    buf_fill(keys, 0)
    buf_fill(counts, 0)
    buf_fill(state, 0)
    for k in irange(0, n / 64) { r += u8_gram_add(b, k * 64, k * 64 + 64, 2, 0, keys, counts, state) }
}
r
