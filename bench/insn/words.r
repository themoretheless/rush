// io_words8 and io_token8 over text with words of 1 to 14 letters
let n = 65536
mut b = u8_buf(n)
mut gap = 3
mut left = 3
for i in irange(0, n) {
    b[i] = 97 + i * 11 % 26
    left -= 1
    if left == 0 { b[i] = 32; gap = gap * 5 % 14 + 1; left = gap + 1 }
}
mut out = i64_buf(n)
mut token = u8_buf(3)
u8_write_str(token, 0, "zzz")
mut r = 0
for i in irange(0, 200) { r += io_words8(b, 0, n, out) + io_token8(b, 0, n, token) }
r
