// Growable integers and bytes, interned names, text output.
//
// Every file in compiler/ is written in the part of the language that Rush 1
// (the assembly-written seed) and Rush 2 (this compiler) read the same way:
//   - functions with declared parameter and result types, struct, let, mut,
//     if, while, for i in irange(a, b), return, break, continue
//   - int, bool, str, i64_buf, u8_buf and structures of them (32 fields at most)
//   - conditions are bool; a structure or buffer has one name at a time and is
//     changed through a mut parameter by its full path (m.ins.op[v])
//   - constants are functions without parameters in capitals
//   - no bitwise "or" sign: bor(a, b)
//   - no escapes in strings: Rush 1 keeps the backslash, so put(o, 10) ends a line

fn bor(a: int, b: int) -> int { return (a ^ b) ^ (a & b) }
fn min2(a: int, b: int) -> int { if a < b { return a } ; return b }
fn max2(a: int, b: int) -> int { if a > b { return a } ; return b }
fn b2i(c: bool) -> int { if c { return 1 } ; return 0 }
fn ult(a: int, b: int) -> bool { return (a ^ (1 << 63)) < (b ^ (1 << 63)) }        // unsigned

// Bits of a word that are set; zero bits below the lowest and above the highest one that is set, 64 for zero
fn pop64(x: int) -> int {
    let a = x - ((x >> 1) & 0x5555555555555555)
    let b = (a & 0x3333333333333333) + ((a >> 2) & 0x3333333333333333)
    let c = (b + (b >> 4)) & 0x0F0F0F0F0F0F0F0F
    return ((c * 0x0101010101010101) >> 56) & 255
}
fn ctz64(x: int) -> int { return pop64((x & (0 - x)) - 1) }
fn clz64(x: int) -> int {
    if x <= 0 { return if x == 0 { 64 } else { 0 } }
    mut n = 63
    mut v = x
    if v >= 4294967296 { n -= 32 ; v = v >> 32 }
    if v >= 65536 { n -= 16 ; v = v >> 16 }
    if v >= 256 { n -= 8 ; v = v >> 8 }
    if v >= 16 { n -= 4 ; v = v >> 4 }
    if v >= 4 { n -= 2 ; v = v >> 2 }
    return if v >= 2 { n - 1 } else { n }
}

// A table that cannot grow ends the compilation: going on without its content would be worse
fn no_memory() { die("error E0999: the program is too large for the memory of the compiler") }

// A larger buffer with the first `used` elements of b, 0 behind them. b is gone then: compiler/self/host2.rush, which has these two for the
// compiler that compiles itself, gives its memory back
fn ints_wider(b: i64_buf, used: int, n: int) -> i64_buf {
    mut nb = i64_buf(n)
    if len(nb) < n { no_memory() }
    buf_copy(nb, 0, b, 0, used)
    return nb
}
fn bytes_wider(b: u8_buf, used: int, n: int) -> u8_buf {
    mut nb = u8_buf(n)
    if len(nb) < n { no_memory() }
    buf_copy(nb, 0, b, 0, used)
    return nb
}

// How much larger a full table becomes. Rush 1 gives nothing back, but pages that nobody has touched cost nothing: a large table grows by eight, so
// that its old buffers are a seventh of it and not as much again
fn wider_size(n: int) -> int { return if n >= 32768 { n * 8 } else { n * 2 } }

// ---- growable integers --------------------------------------------------------
struct Ints { d: i64_buf, n: int }

fn ints_new(cap: int) -> Ints { return Ints { d: i64_buf(max2(cap, 8)), n: 0 } }

fn ints_room(mut v: Ints, extra: int) {
    let need = v.n + extra
    if need > len(v.d) {
        mut c = wider_size(len(v.d))
        while c < need { c = c * 2 }
        v.d = ints_wider(v.d, v.n, c)
    }
}

// v.d[i] and v.d[i] = x for an i or x whose computation may let v grow: `v.d[i]` alone looks for the memory of v first
fn ints_at(v: Ints, i: int) -> int { return v.d[i] }
fn ints_set(mut v: Ints, i: int, x: int) { v.d[i] = x }
fn ints_push(mut v: Ints, x: int) -> int {
    if v.n == len(v.d) { ints_room(v, 1) }
    let at = v.n
    v.d[at] = x
    v.n = at + 1
    return at
}

fn ints_pop(mut v: Ints) -> int {
    v.n -= 1
    return v.d[v.n]
}

// Length n, new elements equal to x
fn ints_fill(mut v: Ints, n: int, x: int) {
    v.n = 0
    ints_room(v, n)
    mut i = 0
    while i < n {
        v.d[i] = x
        i += 1
    }
    v.n = n
}

// ---- growable bytes -----------------------------------------------------------
struct Bytes { d: u8_buf, n: int }

fn bytes_new(cap: int) -> Bytes { return Bytes { d: u8_buf(max2(cap, 16)), n: 0 } }

fn bytes_room(mut b: Bytes, extra: int) {
    let need = b.n + extra
    if need > len(b.d) {
        mut c = wider_size(len(b.d))
        while c < need { c = c * 2 }
        b.d = bytes_wider(b.d, b.n, c)
    }
}

fn put(mut b: Bytes, c: int) {
    if b.n == len(b.d) { bytes_room(b, 1) }
    b.d[b.n] = c & 255
    b.n += 1
}

fn put_str(mut b: Bytes, s: str) {
    let n = len(s)
    bytes_room(b, n)
    mut i = 0
    while i < n {
        b.d[b.n + i] = s[i]
        i += 1
    }
    b.n += n
}

fn put_slice(mut b: Bytes, src: u8_buf, at: int, n: int) {
    bytes_room(b, n)
    buf_copy(b.d, b.n, src, at, n)
    b.n += n
}

fn put_int(mut b: Bytes, value: int) {
    if value < 0 {
        put(b, 45)
        if value == (1 << 63) {
            put_str(b, "9223372036854775808")
            return
        }
        put_int(b, 0 - value)
        return
    }
    if value >= 10 { put_int(b, value / 10) }
    put(b, 48 + value % 10)
}

fn hex_digit(v: int) -> int { if v < 10 { return 48 + v } ; return 87 + v }

// The low `digits` hexadecimal digits
fn put_hex(mut b: Bytes, value: int, digits: int) {
    mut i = digits - 1
    while i >= 0 {
        put(b, hex_digit((value >> (i * 4)) & 15))
        i -= 1
    }
}

fn put_u32(mut b: Bytes, v: int) {
    bytes_room(b, 4)
    mut i = 0
    while i < 4 {
        b.d[b.n + i] = (v >> (i * 8)) & 255
        i += 1
    }
    b.n += 4
}

fn put_u64(mut b: Bytes, v: int) {
    bytes_room(b, 8)
    mut i = 0
    while i < 8 {
        b.d[b.n + i] = (v >> (i * 8)) & 255
        i += 1
    }
    b.n += 8
}

fn get_u32(b: Bytes, at: int) -> int {
    return b.d[at] + (b.d[at + 1] << 8) + (b.d[at + 2] << 16) + (b.d[at + 3] << 24)
}

fn set_u32(mut b: Bytes, at: int, v: int) {
    mut i = 0
    while i < 4 {
        b.d[at + i] = (v >> (i * 8)) & 255
        i += 1
    }
}

fn get_u64(b: Bytes, at: int) -> int { return get_u32(b, at) + (get_u32(b, at + 4) << 32) }

fn set_u64(mut b: Bytes, at: int, v: int) {
    set_u32(b, at, v)
    set_u32(b, at + 4, v >> 32)
}

// ---- interned names -------------------------------------------------------------
// A name is a small integer; name 0 is the empty one. The numbers follow the text, never the hash, so the key may be random
struct Names { text: Bytes, start: Ints, size: Ints, hash: Ints, slots: i64_buf, key: int }

fn names_new() -> Names { return names_keyed(1) }
fn names_keyed(seed: int) -> Names {
    mut t = Names { text: bytes_new(4096), start: ints_new(512), size: ints_new(512), hash: ints_new(512), slots: i64_buf(1024), key: key_of(seed) }
    name_of_str(t, "")
    return t
}

// Hashes are polynomials over the prime 2^31 - 1 with a key: whoever does not know the key cannot make texts that collide
fn m31(x: int) -> int {
    let y = (x & 2147483647) + (x >> 31)
    return (y & 2147483647) + (y >> 31)
}
fn key_of(seed: int) -> int { return m31(1220703125 + ((seed ^ (seed >> 32)) & 1073741823)) }

fn hash_bytes(d: u8_buf, at: int, n: int, key: int) -> int {
    mut h = n + 1
    mut i = at
    let end = at + n
    while i < end {
        h = m31(h * key + d[i] + 1)
        i += 1
    }
    return h
}

fn same_name(t: Names, id: int, d: u8_buf, at: int, n: int) -> bool {
    if t.size.d[id] != n { return false }
    let s = t.start.d[id]
    mut i = 0
    while i < n {
        if t.text.d[s + i] != d[at + i] { return false }
        i += 1
    }
    return true
}

fn names_grow(mut t: Names) {
    let n = len(t.slots) * 2
    mut fresh = i64_buf(n)
    if len(fresh) < n { no_memory() }
    mut id = 0
    while id < t.start.n {
        mut p = t.hash.d[id] & (n - 1)
        while fresh[p] != 0 { p = (p + 1) & (n - 1) }
        fresh[p] = id + 1
        id += 1
    }
    t.slots = fresh
}

// The name with these bytes, a new one if it was not seen before
fn name_of(mut t: Names, d: u8_buf, at: int, n: int) -> int {
    let h = hash_bytes(d, at, n, t.key)
    if t.start.n * 2 >= len(t.slots) { names_grow(t) }
    let mask = len(t.slots) - 1
    mut p = h & mask
    while t.slots[p] != 0 {
        let id = t.slots[p] - 1
        if t.hash.d[id] == h {
            if same_name(t, id, d, at, n) { return id }
        }
        p = (p + 1) & mask
    }
    let fresh = t.start.n
    ints_push(t.start, t.text.n)
    ints_push(t.size, n)
    ints_push(t.hash, h)
    put_slice(t.text, d, at, n)
    t.slots[p] = fresh + 1
    return fresh
}

fn name_of_str(mut t: Names, s: str) -> int {
    mut b = bytes_new(len(s))
    put_str(b, s)
    return name_of(t, b.d, 0, b.n)
}

fn put_name(mut b: Bytes, t: Names, id: int) {
    let s = t.start.d[id]
    let n = t.size.d[id]
    bytes_room(b, n)
    mut i = 0
    while i < n {
        b.d[b.n + i] = t.text.d[s + i]
        i += 1
    }
    b.n += n
}

fn name_is(t: Names, id: int, s: str) -> bool {
    let n = len(s)
    if t.size.d[id] != n { return false }
    let at = t.start.d[id]
    mut i = 0
    while i < n {
        if t.text.d[at + i] != s[i] { return false }
        i += 1
    }
    return true
}

// ---- files ------------------------------------------------------------------------
fn write_out(fd: int, b: Bytes) -> int {
    mut done = 0
    while done < b.n {
        let k = io_write(fd, b.d, done, b.n - done)
        if k <= 0 { return 0 - 1 }
        done += k
    }
    return 0
}

fn read_file(path: str) -> Bytes {
    mut b = bytes_new(65536)
    let fd = io_open(path, 0)
    if fd < 0 {
        b.n = 0 - 1
        return b
    }
    while true {
        bytes_room(b, 65536)
        let k = io_read(fd, b.d, b.n, 65536)
        if k <= 0 { break }
        b.n += k
    }
    io_close(fd)
    return b
}

fn die(s: str) {
    mut b = bytes_new(256)
    put_str(b, s)
    put(b, 10)
    write_out(2, b)
    assert(false, "stopped")
}
