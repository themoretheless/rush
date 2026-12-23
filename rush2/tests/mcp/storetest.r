// Random work on a Store, compared with one buffer per text
struct Model { a0: Bytes, a1: Bytes, a2: Bytes, a3: Bytes }

fn step(mut s: Store, mut h: Ints, mut b: Bytes, i: int, r: int) -> bool {
    let k = (r >> 8) & 7
    let n = (r >> 12) & 1023
    if k < 4 {
        mut x = bytes_new(1024)
        for j in irange(0, n) { put(x, r + j * 7) }
        st_add(s, h.d[i], x)
        put_slice(b, x.d, 0, x.n)
    }
    if k == 4 { st_byte(s, h.d[i], r) ; put(b, r) }
    if k == 5 {
        let c = min2(n, b.n)
        st_drop(s, h.d[i], c)
        for j in irange(c, b.n) { b.d[j - c] = b.d[j] }
        b.n -= c
    }
    if k == 6 && (r & 7) == 0 {
        st_free(s, h.d[i])
        h.d[i] = st_new(s)
        b.n = 0
    }
    if k == 7 && (r & 15) == 0 { st_clear(s, h.d[i]) ; b.n = 0 }
    return st_is(s, h.d[i], b)
}

fn main() -> int {
    mut s = store_new(64)
    mut m = Model { a0: bytes_new(65536), a1: bytes_new(65536), a2: bytes_new(65536), a3: bytes_new(65536) }
    mut h = ints_new(8)
    for i in irange(0, 4) { ints_push(h, st_new(s)) }
    mut r = 12345
    mut bad = 0
    mut most = 0
    for round in irange(0, 20000) {
        r = (r * 1103515245 + 12345) & 1099511627775
        let i = (r >> 24) & 3
        mut good = true
        if i == 0 { good = step(s, h, m.a0, 0, r >> 3) }
        if i == 1 { good = step(s, h, m.a1, 1, r >> 3) }
        if i == 2 { good = step(s, h, m.a2, 2, r >> 3) }
        if i == 3 { good = step(s, h, m.a3, 3, r >> 3) }
        if !good { bad += 1 }
        if (round & 63) == 0 {
            if !st_is(s, h.d[0], m.a0) || !st_is(s, h.d[1], m.a1) || !st_is(s, h.d[2], m.a2) || !st_is(s, h.d[3], m.a3) { bad += 1 }
        }
        most = max2(most, len(s.m.d))
        for q in irange(0, 4) { if st_size(s, h.d[q]) > 60000 { st_clear(s, h.d[q]) ; if q == 0 { m.a0.n = 0 } ; if q == 1 { m.a1.n = 0 } ; if q == 2 { m.a2.n = 0 } ; if q == 3 { m.a3.n = 0 } } }
    }
    mut o = bytes_new(64)
    if bad == 0 && most < 8000000 { put_str(o, "ok store") } else { put_str(o, "BAD store ") ; put_int(o, bad) ; put(o, 32) ; put_int(o, most) }
    put(o, 10)
    write_out(1, o)
    return 0
}
