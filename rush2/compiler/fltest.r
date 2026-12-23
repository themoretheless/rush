fn main() -> int {
    let b = read_file(io_arg(0))
    mut o = bytes_new(65536)
    mut r = ints_new(4)
    mut at = 0
    for i in irange(0, b.n) {
        if b.d[i] == 10 {
            dec_float(b.d, at, i, r)
            put_hex(o, r.d[0], 16) ; put(o, 32) ; put_hex(o, r.d[1], 8) ; put(o, 10)
            at = i + 1
        }
    }
    write_out(1, o)
    return 0
}
