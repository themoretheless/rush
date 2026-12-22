// u8_count_records: a needle of one byte, a rare long one, none at all
let n = 1 << 20
mut b = u8_buf(n)
for i in irange(0, n) { b[i] = 97 + (i * 7 + (i >> 5)) % 23 }
for i in irange(0, n / 40) { b[i * 40 + 39] = 10 }
mut r = 0
for i in irange(0, 40) {
    r += u8_count_records(b, n, 10, "a") + u8_count_records(b, n, 10, "abcdefghijk") + u8_count_records(b, n, 10, "")
}
r
