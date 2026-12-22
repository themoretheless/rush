// io_ramp64: a plain progression, then one that starts again
mut out = i64_buf(4096)
mut r = 0
for i in irange(0, 10000) {
    r += io_ramp64(out, 0, 4096, i, 3, 0) + io_ramp64(out, 0, 4096, i, 3, 64)
}
r + out[4095]
