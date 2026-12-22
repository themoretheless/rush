// The kernels over bytes and columns against plain loops: random data, then a
// table of refused arguments. One program for both architectures, so a kernel
// that answers differently on one of them fails there.
//
//   rush --io tests/rush/kernel_checks.r

struct Rng { seed: int }

fn below(mut g: Rng, n: int) -> int {
    g.seed = (g.seed * 1103515245 + 12345) & 0x7FFFFFFFFFFF
    return (g.seed >> 16) % n
}

fn random_bytes(mut g: Rng, n: int, first: int, kinds: int) -> u8_buf {
    mut b = u8_buf(n)
    for i in irange(0, n) { b[i] = first + below(g, kinds) }
    return b
}

fn same_bytes(a: u8_buf, b: u8_buf) -> bool {
    if len(a) != len(b) { return false }
    for i in irange(0, len(a)) { if a[i] != b[i] { return false } }
    return true
}

fn same_words(a: i64_buf, b: i64_buf) -> bool {
    if len(a) != len(b) { return false }
    for i in irange(0, len(a)) { if a[i] != b[i] { return false } }
    return true
}

fn is_space(c: int) -> bool { return c == 32 || (c >= 9 && c <= 13) }

fn lower(c: int) -> int {
    if c >= 65 && c <= 90 { return c + 32 }
    return c
}

// ---- records ----

fn slow_records(b: u8_buf, end: int, sep: int, needle: str) -> int {
    mut n = end
    if n > len(b) { n = len(b) }
    if n <= 0 || len(needle) > n { return 0 }
    for i in irange(0, len(needle)) { if needle[i] == (sep & 255) { return 0 } }
    mut count = 0
    mut start = 0
    while start < n {
        mut stop = start
        while stop < n && b[stop] != (sep & 255) { stop += 1 }
        mut found = false
        mut p = start
        while !found && p + len(needle) <= stop {
            mut k = 0
            while k < len(needle) && b[p + k] == needle[k] { k += 1 }
            if k == len(needle) { found = true }
            p += 1
        }
        if found { count += 1 }
        start = stop + 1
    }
    return count
}

fn check_records(mut g: Rng) -> int {
    let n = below(g, 300)
    let b = random_bytes(g, n, 97, 2 + below(g, 4))
    mut width = below(g, 12)
    if below(g, 8) == 0 { width = below(g, 40) }
    mut raw = random_bytes(g, width, 97, 2 + below(g, 3))
    // A needle cut from the data itself is found even when it is long
    if width <= n && below(g, 2) == 0 {
        let at = below(g, n - width + 1)
        for i in irange(0, width) { raw[i] = b[at + i] }
    }
    let needle = str_from_u8(raw, 0, width)
    mut end = n
    if below(g, 3) == 0 { end = below(g, n + 20) - 5 }
    mut sep = 97 + below(g, 6)
    if below(g, 5) == 0 { sep += 256 }
    if u8_count_records(b, end, sep, needle) != slow_records(b, end, sep, needle) { return 1 }
    return 0
}

// ---- concat and gather ----

fn span(off: int, n: int) -> int { return (off << 32) + n }

fn check_concat(mut g: Rng) -> int {
    let src = random_bytes(g, 200, 0, 256)
    let count = below(g, 9)
    mut spans = i64_buf(count)
    mut dst = random_bytes(g, 40 + below(g, 700), 0, 256)
    mut want = u8_buf(len(dst))
    for i in irange(0, len(dst)) { want[i] = dst[i] }
    let start = below(g, 45)
    mut at = start
    mut ok = start <= len(dst)
    for i in irange(0, count) {
        let off = below(g, 200)
        mut n = below(g, 201 - off)
        if below(g, 2) == 0 && n > 20 { n = below(g, 20) }
        if below(g, 60) == 0 { n += 250 }
        spans[i] = span(off, n)
        // A refused span keeps what was written before it
        if ok {
            if off + n > 200 || at + n > len(dst) { ok = false } else {
                for k in irange(0, n) { want[at + k] = src[off + k] }
                at += n
            }
        }
    }
    let got = io_concat8(dst, start, src, spans)
    if ok && got != at { return 1 }
    if !ok && got != -22 { return 2 }
    if !same_bytes(dst, want) { return 3 }
    return 0
}

fn check_gather(mut g: Rng) -> int {
    let raw = random_bytes(g, 300, 0, 256)
    let stride = 1 + below(g, 4)
    let prefix = below(g, 4)
    let rows = 1 + below(g, 6)
    let base = below(g, 100)
    mut spans = i64_buf(2 + prefix + rows * stride)
    spans[0] = span(base, stride)
    spans[1] = prefix
    for i in irange(0, prefix + rows * stride) {
        let off = below(g, 300)
        mut n = below(g, 301 - off)
        if below(g, 2) == 0 && n > 40 { n = below(g, 40) }
        spans[2 + i] = span(off, n)
    }
    let start = below(g, 3)
    let count = below(g, 6)
    mut ids = i64_buf(start + count)
    for i in irange(0, start + count) { ids[i] = base + below(g, rows) }
    let cells = prefix + count * stride
    mut out = u8_buf(300 * cells + 1)
    mut x = i64_buf(cells)
    mut y = i64_buf(cells)
    let got = io_gather8(raw, spans, ids, start, count, out, x, y)
    mut at = 0
    for c in irange(0, cells) {
        mut s = spans[2 + c]
        if c >= prefix {
            let row = (c - prefix) / stride
            s = spans[2 + prefix + (ids[start + row] - base) * stride + (c - prefix) % stride]
        }
        let off = s >> 32
        let n = s & 0xFFFFFFFF
        if x[c] != at || y[c] != n { return 1 }
        for k in irange(0, n) { if out[at + k] != raw[off + k] { return 2 } }
        at += n
    }
    if got != at { return 3 }
    // One byte less than the output needs, one row past the table
    if at > 0 && io_gather8(raw, spans, ids, start, count, u8_buf(at - 1), x, y) != -22 { return 4 }
    if count > 0 {
        ids[start + count - 1] = base + rows
        if io_gather8(raw, spans, ids, start, count, out, x, y) != -22 { return 5 }
        ids[start + count - 1] = base - 1
        if io_gather8(raw, spans, ids, start, count, out, x, y) != -22 { return 6 }
    }
    return 0
}

// ---- words ----

// Mostly letters and spaces, now and then a tab, a capital or a byte of UTF-8
fn random_text(mut g: Rng, n: int, unicode: bool) -> u8_buf {
    mut b = u8_buf(n)
    let gap = 2 + below(g, 12)
    for i in irange(0, n) {
        mut c = 97 + below(g, 3)
        let kind = below(g, 40)
        if below(g, gap) == 0 { c = 32 }
        if kind == 0 { c = 8 + below(g, 7) }
        if kind == 1 { c = 64 + below(g, 4) }
        if kind == 2 { c = 89 + below(g, 4) }
        if kind == 3 { c = 0 }
        if kind == 4 { c = 127 }
        b[i] = c
    }
    if unicode && n > 0 { b[below(g, n)] = 128 + below(g, 128) }
    return b
}

fn check_words(mut g: Rng) -> int {
    let n = below(g, 200)
    let b = random_text(g, n, below(g, 4) == 0)
    let start = below(g, n + 1)
    let size = below(g, n - start + 1)
    mut want = i64_buf(size + 1)
    mut out = i64_buf(size + 1)
    mut count = 0
    mut key = 1
    mut width = 0
    mut high = false
    for i in irange(start, start + size) {
        let c = b[i]
        if c >= 128 { high = true }
        if !high {
            if is_space(c) {
                if width >= 1 && width <= 7 { want[count] = key; count += 1 }
                key = 1
                width = 0
            } else {
                key = (key << 8) + lower(c)
                width += 1
            }
        }
    }
    if !high && width >= 1 && width <= 7 { want[count] = key; count += 1 }
    let got = io_words8(b, start, size, out)
    if high { return if got == -1 { 0 } else { 1 } }
    if got != count { return 2 }
    if !same_words(out, want) { return 3 }
    if count > 0 && io_words8(b, start, size, i64_buf(count - 1)) != -22 { return 4 }
    return 0
}

// The search may stop at a match before it sees a byte outside ASCII, so only
// the answers it does give are compared
fn check_token(mut g: Rng) -> int {
    let n = below(g, 120)
    let b = random_text(g, n, false)
    let start = below(g, n + 1)
    let size = below(g, n - start + 1)
    let needle = random_bytes(g, 1 + below(g, 4), 97, 3)
    mut want = 0
    mut p = start
    while p < start + size {
        while p < start + size && is_space(b[p]) { p += 1 }
        mut q = p
        while q < start + size && !is_space(b[q]) { q += 1 }
        if q - p == len(needle) {
            mut k = 0
            while k < len(needle) && lower(b[p + k]) == needle[k] { k += 1 }
            if k == len(needle) { want = 1 }
        }
        p = q
    }
    if io_token8(b, start, size, needle) != want { return 1 }
    return 0
}

// ---- columns ----

fn check_ramp(mut g: Rng) -> int {
    let n = below(g, 60)
    let start = below(g, n + 1)
    let count = below(g, n - start + 1)
    let value = below(g, 1000) - 500
    mut step = below(g, 100) - 50
    if below(g, 8) == 0 { step = 0x7FFFFFFFFFFFFFFF }
    mut period = 0
    if below(g, 2) == 0 { period = below(g, 12) }
    mut out = i64_buf(n)
    mut want = i64_buf(n)
    buf_fill(out, 7)
    buf_fill(want, 7)
    for i in irange(0, count) {
        mut k = i
        if period > 0 { k = i % period }
        want[start + i] = value + k * step
    }
    if io_ramp64(out, start, count, value, step, period) != count { return 1 }
    if !same_words(out, want) { return 2 }
    return 0
}

fn check_columns(mut g: Rng) -> int {
    let n = 1 + below(g, 40)
    let m = below(g, 30)
    mut table = i64_buf(n)
    mut hop = i64_buf(n)
    for i in irange(0, n) { table[i] = below(g, 100000); hop[i] = below(g, n) }
    mut idx = i64_buf(m)
    for i in irange(0, m) { idx[i] = below(g, n) }
    mut a = i64_buf(m)
    mut b = i64_buf(m)
    if buf_gather(a, table, idx, m) != m || buf_gather2(b, table, hop, idx, m) != m { return 1 }
    for i in irange(0, m) { if a[i] != table[idx[i]] || b[i] != table[hop[idx[i]]] { return 2 } }
    mut c = i64_buf(m)
    if buf_gather_join3(a, b, c, table, hop, table, hop, idx) != m { return 3 }
    for i in irange(0, m) {
        if a[i] != table[idx[i]] || b[i] != hop[idx[i]] || c[i] != table[hop[idx[i]]] { return 4 }
    }
    // The indices may be replaced by what they select
    for i in irange(0, m) { a[i] = idx[i] }
    if buf_gather(a, table, a, m) != m { return 5 }
    for i in irange(0, m) { if a[i] != table[idx[i]] { return 6 } }
    if m > 0 {
        idx[below(g, m)] = if below(g, 2) == 0 { n } else { -1 }
        if buf_gather(a, table, idx, m) != -1 || buf_gather2(b, table, hop, idx, m) != -1 { return 7 }
        if buf_gather_join3(a, b, c, table, hop, table, hop, idx) != -1 { return 8 }
    }
    return 0
}

fn check_lookup(mut g: Rng) -> int {
    // Keys of every length, put into the table the way its readers expect
    let rows = 1 + below(g, 12)
    let slots = 16
    mut data = u8_buf(rows * 40)
    mut off = i64_buf(rows)
    mut size = i64_buf(rows)
    mut row_of = i64_buf(slots)
    mut hash_of = i64_buf(slots)
    buf_fill(row_of, -1)
    for r in irange(0, rows) {
        let n = below(g, 40)
        off[r] = r * 40
        size[r] = n
        for i in irange(0, n) { data[r * 40 + i] = 97 + below(g, 2) }
        let key = str_from_u8(data, r * 40, n)
        if u8_ht_lookup(row_of, hash_of, data, off, size, key, slots - 1) == -1 {
            let h = str_hash(key)
            mut s = h & (slots - 1)
            while row_of[s] >= 0 { s = (s + 1) & (slots - 1) }
            row_of[s] = r
            hash_of[s] = h
        }
    }
    for r in irange(0, rows) {
        let key = str_from_u8(data, off[r], size[r])
        let got = u8_ht_lookup(row_of, hash_of, data, off, size, key, slots - 1)
        if got < 0 || got > r || size[got] != size[r] { return 1 }
        if !u8_eq(data, off[got], size[got], key) { return 2 }
    }
    if u8_ht_lookup(row_of, hash_of, data, off, size, "not there", slots - 1) != -1 { return 3 }
    return 0
}

fn check_grams(mut g: Rng) -> int {
    let width = 1 + below(g, 3)
    mut slots = 8 << below(g, 4)
    if width == 1 { slots = 256 }
    let b = random_bytes(g, 80, 97, 2 + below(g, 5))
    let masked = below(g, 2)
    mut keys = i64_buf(slots); mut counts = i64_buf(slots); mut state = i64_buf(slots * 3)
    mut keys2 = i64_buf(slots); mut counts2 = i64_buf(slots); mut state2 = i64_buf(slots * 3)
    mut at = 0
    while at < 80 {
        mut end = at + 1 + below(g, 30)
        if end > 80 { end = 80 }
        let mask = masked * (1 << below(g, 60))
        mut windows = end - at - width + 1
        if windows < 0 { windows = 0 }
        for p in irange(at, at + windows) {
            mut key = 0
            for k in irange(0, width) { key = key * 256 + b[p + k] }
            mut s = key
            if width > 1 { s = hash_i64(key) & (slots - 1) }
            if masked == 1 { state2[slots + s] = state2[slots + s] + mask - (state2[slots + s] & mask) }
            if counts2[s] == 0 {
                keys2[s] = key
                counts2[s] = 1
                state2[s] = end
                mut room = end - p
                if room > 15 { room = 15 }
                if masked == 1 { state2[2 * slots + s] = (p << 4) + room }
            } else if keys2[s] == key {
                if state2[s] != end { counts2[s] = counts2[s] + 1 }
                state2[s] = end
                if masked == 1 {
                    let first = state2[2 * slots + s] >> 4
                    mut room = state2[2 * slots + s] & 15
                    if room > width {
                        if room > end - p { room = end - p }
                        mut k = width
                        while k < room && b[first + k] == b[p + k] { k += 1 }
                        state2[2 * slots + s] = (first << 4) + k
                    }
                }
            }
        }
        if u8_gram_add(b, at, end, width, mask, keys, counts, state) != windows { return 1 }
        if !same_words(keys, keys2) { return 2 }
        if !same_words(counts, counts2) { return 3 }
        if !same_words(state, state2) { return 4 }
        at = end
    }
    return 0
}

// ---- refused arguments ----

fn check_errors() -> int {
    mut b = u8_buf(64)
    mut w = i64_buf(64)
    let one = i64_buf[span(0, 1)]
    if u8_count_records(b, 0, 1, "") != 0 { return 1 }
    if u8_count_records(b, -1, 1, "") != 0 { return 2 }
    if u8_count_records(u8_buf(0), 5, 1, "") != 0 { return 3 }
    if io_concat8(b, 65, u8_buf(4), one) != -22 { return 4 }
    if io_concat8(b, -1, u8_buf(4), one) != -22 { return 5 }
    if io_concat8(b, 64, u8_buf(4), i64_buf(0)) != 64 { return 6 }
    // An output that shares memory with an input
    if io_concat8(b, 0, b, one) != -22 { return 10 }
    if io_concat8(b[0..32], 0, b[31..64], one) != -22 { return 11 }
    if io_concat8(b[31..64], 0, b[0..32], one) != -22 { return 12 }
    if io_concat8(b[8..16], 0, b, one) != -22 { return 13 }
    if io_concat8(b[0..32], 0, b[32..64], one) != 1 { return 14 }
    if io_concat8(b[32..64], 0, b[0..32], one) != 1 { return 15 }

    let spans = i64_buf[1, 0, span(0, 4)]
    let ids = i64_buf(2)
    mut out = u8_buf(8)
    mut x = i64_buf(2)
    mut y = i64_buf(2)
    if io_gather8(b, spans, ids, 0, 2, out, x, y) != 8 { return 20 }
    if io_gather8(b, spans, ids, 0, 2, out, x, x) != -22 { return 21 }
    if io_gather8(b, spans, ids, 0, 2, out, w[0..2], w[1..3]) != -22 { return 22 }
    if io_gather8(b, spans, ids, 0, 2, out, w[0..2], w[2..4]) != 8 { return 23 }
    if io_gather8(b, spans, w[0..2], 0, 2, out, w[1..3], y) != -22 { return 24 }
    if io_gather8(b, spans, w[0..2], 0, 2, out, x, w[1..3]) != -22 { return 25 }
    if io_gather8(b[0..9], spans, ids, 0, 2, b[8..16], x, y) != -22 { return 26 }
    if io_gather8(b[0..8], spans, ids, 0, 2, b[8..16], x, y) != 8 { return 27 }
    if io_gather8(b, spans, ids, 1, 2, out, x, y) != -22 { return 28 }
    if io_gather8(b, i64_buf[1], ids, 0, 1, out, x, y) != -22 { return 29 }
    if io_gather8(b, i64_buf[0, 0, 1], ids, 0, 1, out, x, y) != -22 { return 30 }
    if io_gather8(b, i64_buf[-1, 0, 1], ids, 0, 1, out, x, y) != -22 { return 31 }
    if io_gather8(b, i64_buf[1, 9, 1], ids, 0, 1, out, x, y) != -22 { return 32 }
    if io_gather8(b, spans, ids, 0, -1, out, x, y) != -22 { return 33 }

    if io_ramp64(w, 0, 65, 0, 1, 0) != -22 { return 40 }
    if io_ramp64(w, 0, -1, 0, 1, 0) != -22 { return 41 }
    if io_ramp64(w, 60, 4, 0, 1, -1) != -22 { return 42 }
    if io_ramp64(w, 64, 0, 0, 1, 0) != 0 { return 43 }
    if io_token8(b, 0, 65, u8_buf(1)) != -22 { return 44 }
    if io_token8(b, 0, 8, u8_buf(0)) != -22 { return 45 }
    if io_token8(b, 64, 0, u8_buf(1)) != 0 { return 46 }
    if io_words8(b, 65, 0, w) != -22 { return 47 }
    if io_words8(b, 0, -1, w) != -22 { return 48 }
    if io_words8(b, 64, 0, w) != 0 { return 49 }

    buf_fill(w, 0)
    if buf_gather(w[0..4], w[3..8], i64_buf(4), 4) != -1 { return 60 }
    if buf_gather(w[0..4], w[4..8], i64_buf(4), 4) != 4 { return 61 }
    if buf_gather(w[1..5], table_of(8), w[0..4], 4) != -1 { return 62 }
    if buf_gather(w[0..4], table_of(8), w[1..5], 4) != 4 { return 63 }
    if buf_gather(w, w, i64_buf(4), 4) != -1 { return 64 }
    if buf_gather(w, table_of(4), i64_buf(4), 5) != -1 { return 65 }
    if buf_gather(w, table_of(4), i64_buf(4), -1) != -1 { return 66 }
    buf_fill(w, 0)
    if buf_gather2(w[0..4], w[3..8], i64_buf(4), i64_buf(4), 4) != -1 { return 70 }
    if buf_gather2(w[0..4], table_of(4), w[3..8], i64_buf(4), 4) != -1 { return 71 }
    if buf_gather2(w[0..4], table_of(4), i64_buf(4), w[3..8], 4) != -1 { return 72 }
    if buf_gather2(w[0..4], table_of(4), i64_buf(4), w[4..8], 4) != 4 { return 73 }
    let t = table_of(4)
    let z = i64_buf(4)
    if buf_gather_join3(w[0..4], w[8..12], w[16..20], t, t, t, z, w[3..8]) != -1 { return 74 }
    if buf_gather_join3(w[8..12], w[0..4], w[16..20], t, t, t, z, w[3..8]) != -1 { return 75 }
    if buf_gather_join3(w[8..12], w[16..20], w[0..4], t, t, t, z, w[3..8]) != -1 { return 76 }
    buf_fill(w, 0)
    if buf_gather_join3(w[8..12], w[16..20], w[0..4], t, t, t, z, w[4..8]) != 4 { return 77 }

    mut k = i64_buf(8)
    mut c = i64_buf(8)
    mut s = i64_buf(24)
    if u8_gram_add(b, 0, 4, 2, 0, k, c, s) != 3 { return 80 }
    if u8_gram_add(b, 0, 4, 2, 0, k, k, s) != -1 { return 81 }
    if u8_gram_add(b, 0, 4, 2, 0, w[0..8], w[7..15], s) != -1 { return 82 }
    if u8_gram_add(b, 0, 4, 2, 0, w[0..8], c, w[7..31]) != -1 { return 83 }
    if u8_gram_add(b, 0, 4, 2, 0, k, w[0..8], w[7..31]) != -1 { return 84 }
    if u8_gram_add(b, 0, 4, 0, 0, k, c, s) != -1 { return 85 }
    if u8_gram_add(b, 0, 4, 4, 0, k, c, s) != -1 { return 86 }
    if u8_gram_add(b, 0, 4, 1, 0, k, c, s) != -1 { return 87 }
    if u8_gram_add(b, 4, 0, 2, 0, k, c, s) != -1 { return 88 }
    if u8_gram_add(b, 0, 65, 2, 0, k, c, s) != -1 { return 89 }
    if u8_gram_add(b, 0, 4, 2, 1, k, c, i64_buf(23)) != -1 { return 90 }
    if u8_gram_add(b, 0, 4, 2, 0, i64_buf(6), i64_buf(6), s) != -1 { return 91 }
    if u8_gram_add(b, 0, 1, 2, 0, k, c, s) != 0 { return 92 }
    return 0
}

fn table_of(n: int) -> i64_buf {
    mut t = i64_buf(n)
    for i in irange(0, n) { t[i] = i }
    return t
}

fn main_checks(rounds: int) -> int {
    mut g = Rng { seed: 20261222 }
    let e = check_errors()
    if e != 0 { return 100000 + e }
    for i in irange(0, rounds) {
        region {
            let r = check_records(g)
            if r != 0 { return 1000 + r }
            let c = check_concat(g)
            if c != 0 { return 2000 + c }
            let h = check_gather(g)
            if h != 0 { return 3000 + h }
            let w = check_words(g)
            if w != 0 { return 4000 + w }
            let t = check_token(g)
            if t != 0 { return 5000 + t }
            let p = check_ramp(g)
            if p != 0 { return 6000 + p }
            let k = check_columns(g)
            if k != 0 { return 7000 + k }
            let l = check_lookup(g)
            if l != 0 { return 8000 + l }
            let m = check_grams(g)
            if m != 0 { return 9000 + m }
        }
    }
    return 1337
}

main_checks(1500)
