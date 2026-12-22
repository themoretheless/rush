
// ===========================================================================
// BitSet & RingBuf (#262)
// ===========================================================================

struct BitSet {
    words: i64_buf,
    nbits: int,
    nwords: int
}

/// Allocates a zero-initialized bitset of `nbits0` bits.
pub fn bitset_new(nbits0: int) -> BitSet {
    mut nbits = nbits0
    if nbits < 0 { nbits = 0 }
    if nbits > 1073741824 { nbits = 1073741824 }
    mut nwords = nbits / 64
    if (nbits & 63) != 0 { nwords += 1 }
    if nwords < 1 { nwords = 1 }
    return BitSet {
        words: i64_buf(nwords),
        nbits: nbits,
        nwords: nwords
    }
}

/// Sets bit `idx` to 1. Returns `1` on valid index, `0` if out of bounds.
pub fn bitset_set(mut bs: BitSet, idx: int) -> int {
    if idx < 0 || idx >= bs.nbits { return 0 }
    let w = idx >> 6
    let mask = 1 << (idx & 63)
    if (bs.words[w] & mask) == 0 {
        bs.words[w] = bs.words[w] + mask
    }
    return 1
}

/// Clears bit `idx` to 0. Returns `1` on valid index, `0` if out of bounds.
pub fn bitset_clear(mut bs: BitSet, idx: int) -> int {
    if idx < 0 || idx >= bs.nbits { return 0 }
    let w = idx >> 6
    let mask = 1 << (idx & 63)
    if (bs.words[w] & mask) != 0 {
        bs.words[w] = bs.words[w] - mask
    }
    return 1
}

/// Returns `1` if bit `idx` is set, else `0`.
pub fn bitset_test(bs: BitSet, idx: int) -> int {
    if idx < 0 || idx >= bs.nbits { return 0 }
    let w = idx >> 6
    let mask = 1 << (idx & 63)
    if (bs.words[w] & mask) != 0 { return 1 }
    return 0
}

/// Returns total number of set bits across `bs`.
pub fn bitset_count(bs: BitSet) -> int {
    mut total = 0
    mut i = 0
    while i < bs.nwords {
        mut x = bs.words[i]
        while x != 0 {
            x = x & (x - 1)
            total += 1
        }
        i += 1
    }
    return total
}

/// Clears all bits in `bs`.
pub fn bitset_clear_all(mut bs: BitSet) -> int {
    buf_fill(bs.words, 0)
    return 0
}

struct RingBuf {
    data: i64_buf,
    head: int,
    len: int,
    cap: int
}

/// Allocates a fixed-capacity FIFO ring buffer (minimum capacity 1).
pub fn ring_buf_new(cap0: int) -> RingBuf {
    mut cap = cap0
    if cap < 1 { cap = 1 }
    return RingBuf {
        data: i64_buf(cap),
        head: 0,
        len: 0,
        cap: cap
    }
}

pub fn ring_buf_len(r: RingBuf) -> int { return r.len }
pub fn ring_buf_cap(r: RingBuf) -> int { return r.cap }
pub fn ring_buf_is_empty(r: RingBuf) -> int { if r.len == 0 { return 1 }; return 0 }
pub fn ring_buf_is_full(r: RingBuf) -> int { if r.len >= r.cap { return 1 }; return 0 }

/// Pushes `val` to the back of `r`. Returns `1` on success, `0` if full.
pub fn ring_buf_push(mut r: RingBuf, val: int) -> int {
    if r.len >= r.cap { return 0 }
    mut tail = r.head + r.len
    if tail >= r.cap { tail = tail - r.cap }
    r.data[tail] = val
    r.len += 1
    return 1
}

/// Pops the front value from `r`, or returns `fallback` if empty.
pub fn ring_buf_pop(mut r: RingBuf, fallback: int) -> int {
    if r.len <= 0 { return fallback }
    let v = r.data[r.head]
    mut nh = r.head + 1
    if nh >= r.cap { nh = 0 }
    r.head = nh
    r.len -= 1
    return v
}

/// Returns the front value without removing it, or `fallback` if empty.
pub fn ring_buf_peek(r: RingBuf, fallback: int) -> int {
    if r.len <= 0 { return fallback }
    return r.data[r.head]
}

/// Removes all elements from `r` in O(1).
pub fn ring_buf_clear(mut r: RingBuf) -> int {
    r.head = 0
    r.len = 0
    return 0
}
