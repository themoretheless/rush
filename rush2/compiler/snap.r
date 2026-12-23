// The tables of the front end as they are after the library was read, inside of the compiler itself: a program begins behind the library.
//
// tools/build_rush.sh links the compiler, lets it write its tables (`rush check --tables`), and links it again with them (tools/values.sh). The
// functions that walk through the structures are made by tools/snapgen.py from their definitions. The file is words of 64 bits; a table is a count and
// its numbers in blocks (snap_pack).
//
// f.va is not among them: it holds what this run was told. Reading the library must not change it, which snap_write looks at.

struct Snap { load: bool, w: i64_buf, from: int, at: int, out: Ints, bad: bool }

fn SNAP_MAGIC() -> int { return 0x3130424154485352 }        // RSHTAB01
fn SNAP_HEAD() -> int { return 4 }                            // magic, bytes of the library, sum over it, words in all

fn snap_int(mut s: Snap, x: int) -> int {
    if !s.load { ints_push(s.out, x) ; return x }
    s.at += 1
    return s.w[s.at - 1]
}

// Numbers in blocks of 64: a word with the smallest one * 16 + the bytes of the distances to it (0, 1, 2, 4), then the distances. 8 = the numbers as
// they are, for blocks that lie too far apart
fn snap_pack(mut s: Snap, d: i64_buf, n: int) {
    mut i = 0
    while i < n {
        let end = min2(i + 64, n)
        mut lo = d[i]
        mut hi = d[i]
        for k in irange(i, end) { lo = min2(lo, d[k]) ; hi = max2(hi, d[k]) }
        let far = hi - lo
        mut size = if far == 0 { 0 } else if far < 256 { 1 } else if far < 65536 { 2 } else if far < 4294967296 { 4 } else { 8 }
        if far < 0 || lo < 0 - (1 << 58) || lo > 1 << 58 { size = 8 }
        ints_push(s.out, if size == 8 { 8 } else { lo * 16 + size })
        if size > 0 {
            let each = 8 / size
            mut at = i
            while at < end {
                mut z = 0
                for j in irange(0, each) { if at + j < end { z = bor(z, (if size == 8 { d[at + j] } else { d[at + j] - lo }) << (j * 8 * size)) } }
                ints_push(s.out, z)
                at += each
            }
        }
        i = end
    }
}

// Behind the n numbers d stays zero as it was made
fn snap_unpack(mut s: Snap, mut d: i64_buf, n: int) {
    mut at = s.at
    mut i = 0
    while i < n {
        let head = s.w[at]
        let size = head & 15
        let lo = head >> 4
        at += 1
        if n - i < 64 {
            // The last block is not full
            let each = if size == 0 { 1 } else { 8 / size }
            let mask = if size == 8 { 0 - 1 } else { (1 << (8 * size)) - 1 }
            for k in irange(0, n - i) {
                d[i + k] = if size == 0 { lo } else if size == 8 { s.w[at + k] } else { lo + (lsr(s.w[at + k / each], (k % each) * 8 * size) & mask) }
            }
            if size > 0 { at += (n - i + each - 1) / each }
            i = n
        } else if size == 0 {
            // Fresh memory is zero
            if lo != 0 { for k0 in irange(i, i + 64) { d[k0] = lo } }
            i += 64
        } else if size == 1 {
            for k1 in irange(0, 8) {
                let z = s.w[at + k1]
                let p = i + 8 * k1
                d[p] = lo + (z & 255)
                d[p + 1] = lo + ((z >> 8) & 255)
                d[p + 2] = lo + ((z >> 16) & 255)
                d[p + 3] = lo + ((z >> 24) & 255)
                d[p + 4] = lo + ((z >> 32) & 255)
                d[p + 5] = lo + ((z >> 40) & 255)
                d[p + 6] = lo + ((z >> 48) & 255)
                d[p + 7] = lo + ((z >> 56) & 255)
            }
            at += 8
            i += 64
        } else if size == 2 {
            for k2 in irange(0, 16) {
                let y = s.w[at + k2]
                let q = i + 4 * k2
                d[q] = lo + (y & 65535)
                d[q + 1] = lo + ((y >> 16) & 65535)
                d[q + 2] = lo + ((y >> 32) & 65535)
                d[q + 3] = lo + ((y >> 48) & 65535)
            }
            at += 16
            i += 64
        } else if size == 4 {
            for k4 in irange(0, 32) {
                let x = s.w[at + k4]
                d[i + 2 * k4] = lo + (x & 4294967295)
                d[i + 2 * k4 + 1] = lo + ((x >> 32) & 4294967295)
            }
            at += 32
            i += 64
        } else {
            buf_copy(d, i, s.w, at, 64)
            at += 64
            i += 64
        }
    }
    s.at = at
}

// Tables grow while the program is read, so they get room at once
fn snap_ints(mut s: Snap, mut v: Ints) {
    if !s.load { ints_push(s.out, v.n) ; snap_pack(s, v.d, v.n) ; return }
    let n = snap_int(s, 0)
    v.d = i64_buf(n + n / 4 + 256)
    snap_unpack(s, v.d, n)
    v.n = n
}

fn snap_buf_out(mut s: Snap, b: i64_buf) {
    ints_push(s.out, len(b))
    snap_pack(s, b, len(b))
}
fn snap_buf(mut s: Snap) -> i64_buf {
    let n = snap_int(s, 0)
    mut d = i64_buf(n)
    snap_unpack(s, d, n)
    return d
}

fn snap_bytes(mut s: Snap, mut b: Bytes) {
    if !s.load {
        ints_push(s.out, b.n)
        mut i = 0
        while i < b.n {
            mut z = 0
            for j in irange(0, 8) { if i + j < b.n { z = bor(z, b.d[i + j] << (8 * j)) } }
            ints_push(s.out, z)
            i += 8
        }
        return
    }
    let n = snap_int(s, 0)
    b.d = u8_buf(n + n / 4 + 256)
    b.n = n
    mut v = i64_buf(3)
    v[0] = host_addr(b.d)
    v[1] = s.from + 8 * s.at
    v[2] = n
    host_copy(v)
    s.at += (n + 7) / 8
}

fn snap_new(load: bool) -> Snap { return Snap { load: load, w: i64_buf(1), from: 0, at: 0, out: ints_new(if load { 8 } else { 1048576 }), bad: false } }

// A sum over the library that lies inside: every 61st word counts, which any other library changes at least by its size
fn snap_sum(at: int, bytes: int) -> int {
    mut w = i64_buf(1)
    mut v = i64_buf(2)
    v[0] = at
    v[1] = bytes / 8
    host_window_i(w, v)
    mut x = bytes
    mut i = 0
    while i < bytes / 8 {
        x = (x ^ w[i]) * 6364136223846793005
        x = x ^ (x >> 29)
        i += 61
    }
    // The window goes back before anybody could free it
    host_window_i(w, v)
    return x
}

// Does the table buffer at `from` (`len` bytes) match the library at `lib` (`bytes` bytes)?
fn snap_check(from: int, raw_bytes: int, lib: int, bytes: int) -> bool {
    if from == 0 || raw_bytes < 8 * SNAP_HEAD() || (from & 7) != 0 { return false }
    mut w = i64_buf(1)
    mut v = i64_buf(2)
    v[0] = from
    v[1] = SNAP_HEAD()
    host_window_i(w, v)
    let good = w[0] == SNAP_MAGIC() && w[1] == bytes && w[2] == snap_sum(lib, bytes) && 8 * w[3] <= raw_bytes
    host_window_i(w, v)
    return good
}

// Is there a set of tables for exactly the library at `lib`? Its address, 0 = none
fn snap_find(mut h: Host, lib: int, bytes: int) -> int {
    let from = host_named(h, "rush_tables")
    let to = host_named(h, "rush_tables_end")
    return if snap_check(from, to - from, lib, bytes) { from } else { 0 }
}

// The tables at `from` into a new front end; what f.va holds stays
fn snap_read(mut f: Front, from: int) {
    mut s = snap_new(true)
    mut v = i64_buf(2)
    v[0] = from
    v[1] = SNAP_HEAD()
    host_window_i(s.w, v)
    let words = s.w[3]
    host_window_i(s.w, v)
    v[0] = from
    v[1] = words
    host_window_i(s.w, v)
    s.from = from
    s.at = SNAP_HEAD()
    snap_Front(s, f)
    host_window_i(s.w, v)
}
