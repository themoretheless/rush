// io_concat8 and io_gather8 over spans of 1 to 96 bytes
let raw = u8_buf(8192)
let n = 1000
mut spans = i64_buf(n)
mut table = i64_buf(n + 2)
mut ids = i64_buf(n)
table[0] = 1
for i in irange(0, n) {
    spans[i] = ((i * 7 % 8000) << 32) + 1 + i * 13 % 96
    table[i + 2] = spans[i]
    ids[i] = i * 17 % n
}
mut out = u8_buf(n * 96)
mut x = i64_buf(n)
mut y = i64_buf(n)
mut r = 0
for i in irange(0, 1000) {
    r += io_concat8(out, 0, raw, spans) + io_gather8(raw, table, ids, 0, n, out, x, y)
}
r
