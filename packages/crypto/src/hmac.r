// Constant-time byte comparison and RFC 2104 HMAC-SHA256 (Pure Rush)

// Constant-time equality over n bytes. Never returns early on byte mismatch.
// Returns 1 if equal, 0 otherwise (including invalid bounds).
pub fn ct_eq_buf(a: u8_buf, a_off: int, b: u8_buf, b_off: int, n: int) -> int {
    if n < 0 || a_off < 0 || b_off < 0 { return 0 }
    if a_off > len(a) || n > len(a) - a_off || b_off > len(b) || n > len(b) - b_off { return 0 }
    mut diff = 0
    mut i = 0
    while i < n {
        let x = (a[a_off + i] & 255) ^ (b[b_off + i] & 255)
        diff = (diff ^ x) + (diff & x)
        i += 1
    }
    if diff == 0 { return 1 }
    return 0
}

// Constant-time equality for two strings of equal length (zeroizes temporary buffers).
pub fn ct_eq_str(a: str, b: str) -> int {
    let na = len(a)
    let nb = len(b)
    if na != nb { return 0 }
    if na == 0 { return 1 }
    mut eq = 0
    region {
        mut ba = u8_buf(na + 4)
        mut bb = u8_buf(nb + 4)
        let _wa = u8_write_str(ba, 0, a)
        let _wb = u8_write_str(bb, 0, b)
        eq = ct_eq_buf(ba, 0, bb, 0, na)
        buf_fill(ba, 0)
        buf_fill(bb, 0)
    }
    return eq
}

// RFC 2104 HMAC-SHA256 writing 32 raw MAC bytes into out[out_off..out_off+32].
// Zeroizes intermediate key/pad buffers before returning.
// Returns 32 on success, or -1 on invalid bounds.
pub fn hmac_sha256_bytes(key: u8_buf, k_off: int, k_len: int, msg: u8_buf, m_off: int, m_len: int, mut out: u8_buf, out_off: int) -> int {
    if k_len < 0 || k_off < 0 || k_off > len(key) || k_len > len(key) - k_off { return -1 }
    if m_len < 0 || m_off < 0 || m_off > len(msg) || m_len > len(msg) - m_off { return -1 }
    if out_off < 0 || out_off + 32 > len(out) { return -1 }

    mut kblk = u8_buf(64)
    if k_len > 64 {
        if sha256_bytes(key, k_off, k_len, kblk, 0) != 32 { return -1 }
    } else if k_len > 0 {
        buf_copy(kblk, 0, key, k_off, k_len)
    }

    mut sc = _Sha256Scratch { k: i64_buf(64), w: i64_buf(64), tail: u8_buf(128) }
    mut h = i64_buf(8)
    mut pad = u8_buf(64)
    mut inner_hash = u8_buf(32)
    sha256_init_k(sc.k)

    mut i = 0
    while i < 64 { pad[i] = (kblk[i] & 255) ^ 54; i += 1 }
    sha256_init_h(h)
    sha256_compress(h, pad, 0, sc.k, sc.w)
    mut pos = m_off
    mut left = m_len
    while left >= 64 {
        sha256_compress(h, msg, pos, sc.k, sc.w)
        pos += 64
        left -= 64
    }
    sha256_finalize_state(h, msg, pos, left, 64 + m_len, sc)
    sha256_store_be(h, inner_hash, 0)

    i = 0
    while i < 64 { pad[i] = (kblk[i] & 255) ^ 92; i += 1 }
    buf_fill(kblk, 0)
    sha256_init_h(h)
    sha256_compress(h, pad, 0, sc.k, sc.w)
    buf_fill(pad, 0)
    sha256_finalize_state(h, inner_hash, 0, 32, 96, sc)
    sha256_store_be(h, out, out_off)
    buf_fill(inner_hash, 0)
    buf_fill(sc.tail, 0)
    buf_fill(sc.w, 0)
    buf_fill(h, 0)
    return 32
}

// RFC 2104 HMAC-SHA256 returning 64 lowercase hex characters.
pub fn hmac_sha256_hex(key: u8_buf, k_off: int, k_len: int, msg: u8_buf, m_off: int, m_len: int) -> str {
    mut mac = u8_buf(32)
    if hmac_sha256_bytes(key, k_off, k_len, msg, m_off, m_len, mac, 0) != 32 { return "" }
    let s = crypto_bytes_to_hex(mac, 0, 32)
    buf_fill(mac, 0)
    return s
}

// RFC 2104 HMAC-SHA256 convenience wrapper for string key and message.
pub fn hmac_sha256_str(key: str, msg: str) -> str {
    let kn = len(key)
    let mn = len(msg)
    mut kb = u8_buf(kn + 4)
    mut mb = u8_buf(mn + 4)
    if kn > 0 { let _wk = u8_write_str(kb, 0, key) }
    if mn > 0 { let _wm = u8_write_str(mb, 0, msg) }
    let res = hmac_sha256_hex(kb, 0, kn, mb, 0, mn)
    buf_fill(kb, 0)
    return res
}
