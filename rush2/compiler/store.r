// Many texts that grow, shrink and disappear, kept in one piece of memory: buffers of connections, answers, logs.
// A text is a number, 0 = none. Its bytes are st.m.d[st.at.d[h] .. + st.n.d[h]] until the next call that adds to any text.

struct Store { m: Bytes, old: Bytes, at: Ints, n: Ints, cap: Ints, free: Ints, dead: int }

fn store_new(size: int) -> Store {
    mut s = Store { m: bytes_new(size), old: bytes_new(16), at: ints_new(256), n: ints_new(256), cap: ints_new(256), free: ints_new(256), dead: 0 }
    ints_push(s.at, 0)
    ints_push(s.n, 0)
    ints_push(s.cap, 0)
    return s
}

fn st_new(mut s: Store) -> int {
    if s.free.n > 0 {
        let h = ints_pop(s.free)
        s.at.d[h] = 0
        s.n.d[h] = 0
        s.cap.d[h] = 0
        return h
    }
    ints_push(s.at, 0)
    ints_push(s.n, 0)
    return ints_push(s.cap, 0)
}

fn st_free(mut s: Store, h: int) {
    if h <= 0 { return }
    s.dead += s.cap.d[h]
    s.n.d[h] = 0
    s.cap.d[h] = 0
    ints_push(s.free, h)
}

// Empties a text and keeps its memory
fn st_clear(mut s: Store, h: int) { if h > 0 { s.n.d[h] = 0 } }

// Moves everything that is alive to the front of the other buffer
fn st_pack(mut s: Store, extra: int) {
    mut live = 0
    for h in irange(1, s.at.n) { live += s.n.d[h] }
    s.old.n = 0
    // Room for what is alive, half as much again, and the new piece
    bytes_room(s.old, live + live / 2 + extra + 4096)
    for h in irange(1, s.at.n) {
        let k = s.n.d[h]
        let to = s.old.n
        if k > 0 { buf_copy(s.old.d, to, s.m.d, s.at.d[h], k) }
        s.old.n = to + k
        s.at.d[h] = to
        s.cap.d[h] = k
    }
    mut t = s.m
    s.m = s.old
    s.old = t
    s.dead = 0
}

// Room for `extra` more bytes at the end of the text
fn st_room(mut s: Store, h: int, extra: int) {
    let need = s.n.d[h] + extra
    if need <= s.cap.d[h] { return }
    let cap = need + need / 2 + 64
    if s.m.n + cap > len(s.m.d) && s.dead * 2 > s.m.n { st_pack(s, cap) }
    bytes_room(s.m, cap)
    let to = s.m.n
    // The last text of all grows where it is
    if s.at.d[h] + s.cap.d[h] == to && s.cap.d[h] > 0 {
        s.m.n = s.at.d[h] + cap
        s.cap.d[h] = cap
        return
    }
    if s.n.d[h] > 0 { buf_copy(s.m.d, to, s.m.d, s.at.d[h], s.n.d[h]) }
    s.dead += s.cap.d[h]
    s.at.d[h] = to
    s.cap.d[h] = cap
    s.m.n = to + cap
}

fn st_put(mut s: Store, h: int, d: u8_buf, at: int, n: int) {
    st_room(s, h, n)
    if n > 0 { buf_copy(s.m.d, s.at.d[h] + s.n.d[h], d, at, n) }
    s.n.d[h] += n
}
fn st_add(mut s: Store, h: int, b: Bytes) { st_put(s, h, b.d, 0, b.n) }

fn st_byte(mut s: Store, h: int, c: int) {
    st_room(s, h, 1)
    s.m.d[s.at.d[h] + s.n.d[h]] = c & 255
    s.n.d[h] += 1
}

// A new text with these bytes
fn st_of(mut s: Store, b: Bytes) -> int {
    let h = st_new(s)
    st_put(s, h, b.d, 0, b.n)
    return h
}

// Takes k bytes away from the front
fn st_drop(mut s: Store, h: int, k: int) {
    s.at.d[h] += k
    s.n.d[h] -= k
    s.cap.d[h] -= k
    s.dead += k
}

fn st_size(s: Store, h: int) -> int { if h <= 0 { return 0 } ; return s.n.d[h] }

fn st_get(s: Store, h: int, mut o: Bytes) {
    if h > 0 { put_slice(o, s.m.d, s.at.d[h], s.n.d[h]) }
}

fn st_is(s: Store, h: int, b: Bytes) -> bool {
    if st_size(s, h) != b.n { return false }
    let at = s.at.d[h]
    for i in irange(0, b.n) {
        if s.m.d[at + i] != b.d[i] { return false }
    }
    return true
}

// ---- rows of integers --------------------------------------------------------------------------
// Tables of the server. Column 0 is the state of a row, 0 = free; a reference to a row is kept as its number + 1, 0 = none.
struct Rows { d: Ints, cols: int, n: int, live: int }

fn tb_new(cols: int) -> Rows { return Rows { d: ints_new(cols * 16), cols: cols, n: 0, live: 0 } }
fn tb(t: Rows, r: int, c: int) -> int { return t.d.d[r * t.cols + c] }
fn tb_set(mut t: Rows, r: int, c: int, v: int) { t.d.d[r * t.cols + c] = v }
fn tb_add(mut t: Rows, r: int, c: int, v: int) { t.d.d[r * t.cols + c] += v }

// A free row with this state, everything else zero
fn tb_row(mut t: Rows, state: int) -> int {
    mut r = 0
    while r < t.n && t.d.d[r * t.cols] != 0 { r += 1 }
    if r == t.n {
        ints_room(t.d, t.cols)
        t.d.n += t.cols
        t.n += 1
    }
    for c in irange(0, t.cols) { t.d.d[r * t.cols + c] = 0 }
    t.d.d[r * t.cols] = state
    t.live += 1
    return r
}

fn tb_clear(mut t: Rows) { t.n = 0 ; t.live = 0 ; t.d.n = 0 }

fn tb_drop(mut t: Rows, r: int) {
    if t.d.d[r * t.cols] == 0 { return }
    t.d.d[r * t.cols] = 0
    t.live -= 1
}
