// u8_ht_lookup: hits and misses in a table three quarters full
let rows = 3072
let slots = 4096
mut data = u8_buf(rows * 12)
mut off = i64_buf(rows)
mut size = i64_buf(rows)
mut row_of = i64_buf(slots)
mut hash_of = i64_buf(slots)
buf_fill(row_of, -1)
for i in irange(0, rows) {
    off[i] = i * 12
    size[i] = u8_write_int(data, i * 12, i * 7919)
    let h = str_hash(str_from_u8(data, off[i], size[i]))
    mut s = h & (slots - 1)
    while row_of[s] >= 0 { s = (s + 1) & (slots - 1) }
    row_of[s] = i
    hash_of[s] = h
}
mut r = 0
for i in irange(0, 200000) {
    r += u8_ht_lookup(row_of, hash_of, data, off, size, "7919", slots - 1) + u8_ht_lookup(row_of, hash_of, data, off, size, "missing", slots - 1)
}
r
