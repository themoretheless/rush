
// ===========================================================================
// BytesBuf — Dynamic Byte & String Builder (#256)
// ===========================================================================

struct BytesBuf {
    data: u8_buf,
    len: int,
    cap: int
}

/// Allocates a `BytesBuf` with at least `cap0` bytes of capacity (minimum 16).
pub fn bytes_buf_with_cap(cap0: int) -> BytesBuf {
    mut cap = cap0
    if cap < 16 { cap = 16 }
    mut data = u8_buf(cap)
    let got = len(data)
    return BytesBuf {
        data: data,
        len: 0,
        cap: got
    }
}

/// Allocates a `BytesBuf` with default capacity (64 bytes).
pub fn bytes_buf_new() -> BytesBuf {
    return bytes_buf_with_cap(64)
}

/// Current number of written bytes in `b`.
pub fn bytes_buf_len(b: BytesBuf) -> int {
    return b.len
}

/// Current allocated capacity in bytes of `b`.
pub fn bytes_buf_cap(b: BytesBuf) -> int {
    return b.cap
}

/// Returns `1` if `b` has zero bytes, else `0`.
pub fn bytes_buf_is_empty(b: BytesBuf) -> int {
    if b.len == 0 { return 1 }
    return 0
}

/// Resets `b.len` to 0 while keeping its backing buffer for zero-alloc reuse.
pub fn bytes_buf_clear(mut b: BytesBuf) -> int {
    b.len = 0
    return 0
}

/// Ensures space for at least `extra` additional bytes. Returns `0` on success, `-1` on invalid size.
pub fn bytes_buf_reserve(mut b: BytesBuf, extra: int) -> int {
    if extra < 0 { return -1 }
    let need = b.len + extra
    if need < b.len { return -1 }
    if need <= b.cap { return 0 }
    mut ncap = b.cap
    if ncap < 16 { ncap = 16 }
    while ncap < need {
        if ncap > 536870912 { return -1 }
        ncap = ncap * 2
    }
    mut nb = u8_buf(ncap)
    if len(nb) < need { return -1 }
    if b.len > 0 {
        if buf_copy(nb, 0, b.data, 0, b.len) != b.len { return -1 }
    }
    b.data = nb
    b.cap = ncap
    return 0
}

/// Appends a single byte (`byte & 255`).
pub fn bytes_buf_push_u8(mut b: BytesBuf, byte: int) -> int {
    if bytes_buf_reserve(b, 1) != 0 { return -1 }
    b.data[b.len] = byte & 255
    b.len += 1
    return 0
}

/// Appends all UTF-8 bytes of `s`.
pub fn bytes_buf_push_str(mut b: BytesBuf, s: str) -> int {
    let n = len(s)
    if n == 0 { return 0 }
    if bytes_buf_reserve(b, n) != 0 { return -1 }
    u8_write_str(b.data, b.len, s)
    b.len += n
    return 0
}

/// Appends `n` bytes from `src[off..off+n]`.
pub fn bytes_buf_push_bytes(mut b: BytesBuf, src: u8_buf, off: int, n: int) -> int {
    if off < 0 || n < 0 || off > len(src) || n > len(src) - off { return -1 }
    if n == 0 { return 0 }
    if bytes_buf_reserve(b, n) != 0 { return -1 }
    if buf_copy(b.data, b.len, src, off, n) != n { return -1 }
    b.len += n
    return 0
}

/// Appends the base-10 decimal representation of `v` (including `INT64_MIN`).
pub fn bytes_buf_push_int(mut b: BytesBuf, v: int) -> int {
    if bytes_buf_reserve(b, 24) != 0 { return -1 }
    b.len += u8_write_int(b.data, b.len, v)
    return 0
}

/// Appends a 16-bit little-endian integer.
pub fn bytes_buf_push_u16_le(mut b: BytesBuf, v: int) -> int {
    if bytes_buf_reserve(b, 2) != 0 { return -1 }
    u8_put_le(b.data, b.len, 2, v)
    b.len += 2
    return 0
}

/// Appends a 32-bit little-endian integer.
pub fn bytes_buf_push_u32_le(mut b: BytesBuf, v: int) -> int {
    if bytes_buf_reserve(b, 4) != 0 { return -1 }
    u8_put_le(b.data, b.len, 4, v)
    b.len += 4
    return 0
}

/// Appends a 64-bit little-endian integer.
pub fn bytes_buf_push_u64_le(mut b: BytesBuf, v: int) -> int {
    if bytes_buf_reserve(b, 8) != 0 { return -1 }
    u8_put_le(b.data, b.len, 8, v)
    b.len += 8
    return 0
}

/// Appends a 32-bit big-endian integer.
pub fn bytes_buf_push_u32_be(mut b: BytesBuf, v: int) -> int {
    if bytes_buf_reserve(b, 4) != 0 { return -1 }
    b.data[b.len] = (v >> 24) & 255
    b.data[b.len + 1] = (v >> 16) & 255
    b.data[b.len + 2] = (v >> 8) & 255
    b.data[b.len + 3] = v & 255
    b.len += 4
    return 0
}

/// Zero-copy view of the backing byte buffer of `b`.
pub fn bytes_buf_data(b: BytesBuf) -> readonly u8_buf {
    return b.data
}

/// Adjusts written length `b.len` within `[0, b.cap]`. Returns `0` on success, `-1` if out of range.
pub fn bytes_buf_set_len(mut b: BytesBuf, n: int) -> int {
    if n < 0 || n > b.cap { return -1 }
    b.len = n
    return 0
}

/// Appends `n` zero bytes to `b`.
pub fn bytes_buf_push_zeros(mut b: BytesBuf, n: int) -> int {
    if n < 0 { return -1 }
    if n == 0 { return 0 }
    if bytes_buf_reserve(b, n) != 0 { return -1 }
    let start = b.len
    mut i = 0
    while i + 8 <= n {
        u8_put_le(b.data, start + i, 8, 0)
        i += 8
    }
    while i < n {
        b.data[start + i] = 0
        i += 1
    }
    b.len += n
    return 0
}

/// Removes the first `n` bytes from `b`, shifting remaining bytes to index `0`.
pub fn bytes_buf_shift_left(mut b: BytesBuf, n: int) -> int {
    if n <= 0 { return 0 }
    if n >= b.len {
        b.len = 0
        return 0
    }
    let rem = b.len - n
    buf_copy(b.data, 0, b.data, n, rem)
    b.len = rem
    return 0
}

/// Converts the written portion of `b` into a Rush `str`.
pub fn bytes_buf_to_str(b: BytesBuf) -> str {
    return str_from_u8(b.data, 0, b.len)
}

/// Copies the written portion of `b` into an exact-sized `u8_buf`.
pub fn bytes_buf_to_u8(b: BytesBuf) -> u8_buf {
    mut out = u8_buf(b.len)
    if b.len > 0 {
        buf_copy(out, 0, b.data, 0, b.len)
    }
    return out
}
