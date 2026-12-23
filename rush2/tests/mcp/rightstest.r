// Lines "KIND<TAB>A<TAB>B": n = normal form of a right, N = the same for a person, c = does A cover B, i = is the address public
fn main() {
    mut lines = read_file(io_arg(0))
    mut p = RightPlaces { home: bytes_new(32), root: bytes_new(32), conf: bytes_new(32) }
    put_str(p.home, "/Users/ann")
    put_str(p.root, "/Users/ann/shop")
    put_str(p.conf, "/Users/ann/.config/rush")
    mut o = bytes_new(65536)
    mut a = bytes_new(256)
    mut b = bytes_new(256)
    mut e = bytes_new(256)
    mut from = 0
    for i in irange(0, lines.n) {
        if lines.d[i] == 10 {
            let kind = lines.d[from]
            mut t = from + 2
            while t < i && lines.d[t] != 9 { t += 1 }
            a.n = 0
            b.n = 0
            e.n = 0
            if kind == 110 || kind == 78 {
                if right_norm(p, lines.d, from + 2, t, kind == 78, a, e) { put_str(o, "ok ") ; put_slice(o, a.d, 0, a.n) ; put_str(o, " | ") ; put_right(p, a.d, 0, a.n, o) } else { put_str(o, "no ") ; put_slice(o, e.d, 0, e.n) }
            }
            if kind == 99 {
                put_slice(a, lines.d, from + 2, t - from - 2)
                put_slice(b, lines.d, t + 1, i - t - 1)
                if right_covers(a, b) { put_str(o, "yes") } else { put_str(o, "no") }
            }
            if kind == 105 {
                mut ok = ip4_read(lines.d, from + 2, t, a)
                if !ok { a.n = 0 ; ok = ip6_read(lines.d, from + 2, t, a) }
                if !ok { put_str(o, "bad") } else { if ip_public(a.d, 0, a.n) { put_str(o, "public") } else { put_str(o, "private") } }
            }
            put(o, 10)
            from = i + 1
        }
    }
    write_out(1, o)
}
