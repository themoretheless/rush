// RFC 5869 HKDF-SHA256 and RFC 2898 PBKDF2-HMAC-SHA256 (Pure Rush)

// RFC 5869 §2.2 HKDF-Extract(salt, IKM) -> 32-byte PRK written to prk_out[out_off..out_off+32].
// Returns 32 on success, or -1 on invalid bounds.
pub fn hkdf_sha256_extract(
    salt: u8_buf, s_off: int, s_len: int,
    ikm: u8_buf, i_off: int, i_len: int,
    mut prk_out: u8_buf, out_off: int
) -> int {
    if s_len < 0 || s_off < 0 || s_off + s_len > len(salt) { return -1 }
    if i_len < 0 || i_off < 0 || i_off + i_len > len(ikm) { return -1 }
    if out_off < 0 || out_off + 32 > len(prk_out) { return -1 }
    if s_len == 0 {
        mut zsalt = u8_buf(32)
        return hmac_sha256_bytes(zsalt, 0, 32, ikm, i_off, i_len, prk_out, out_off)
    }
    return hmac_sha256_bytes(salt, s_off, s_len, ikm, i_off, i_len, prk_out, out_off)
}

// RFC 5869 §2.3 HKDF-Expand(PRK, info, L) -> L bytes OKM written to okm_out[out_off..out_off+okm_len].
// Uses full `prk` buffer (len >= 32). Zeroizes intermediate T buffers before returning.
// Returns okm_len on success, or -1 on invalid arguments/bounds.
pub fn hkdf_sha256_expand(
    prk: u8_buf,
    info: u8_buf, inf_off: int, inf_len: int,
    mut okm_out: u8_buf, out_off: int, okm_len: int
) -> int {
    let p_len = len(prk)
    if p_len < 32 { return -1 }
    if inf_len < 0 || inf_off < 0 || inf_off + inf_len > len(info) { return -1 }
    if okm_len < 0 || okm_len > 8160 { return -1 } // 255 * 32
    if out_off < 0 || out_off + okm_len > len(okm_out) { return -1 }
    if okm_len == 0 { return 0 }

    let n_blocks = (okm_len + 31) / 32
    mut t_prev = u8_buf(32)
    mut t_cur = u8_buf(32)
    mut msg = u8_buf(32 + inf_len + 1)
    mut written = 0
    mut ctr = 1
    while ctr <= n_blocks {
        mut ml = 0
        if ctr > 1 {
            buf_copy(msg, 0, t_prev, 0, 32)
            ml = 32
        }
        if inf_len > 0 {
            buf_copy(msg, ml, info, inf_off, inf_len)
            ml += inf_len
        }
        msg[ml] = ctr & 255
        ml += 1
        let rc = hmac_sha256_bytes(prk, 0, p_len, msg, 0, ml, t_cur, 0)
        if rc != 32 {
            buf_fill(t_prev, 0)
            buf_fill(t_cur, 0)
            buf_fill(msg, 0)
            return -1
        }
        mut take = okm_len - written
        if take > 32 { take = 32 }
        buf_copy(okm_out, out_off + written, t_cur, 0, take)
        written += take
        buf_copy(t_prev, 0, t_cur, 0, 32)
        ctr += 1
    }
    buf_fill(t_prev, 0)
    buf_fill(t_cur, 0)
    buf_fill(msg, 0)
    return okm_len
}

// Combined RFC 5869 HKDF-SHA256 (Extract + Expand) over full buffers.
pub fn hkdf_sha256_bytes(
    salt: u8_buf, ikm: u8_buf, info: u8_buf,
    mut okm_out: u8_buf, okm_len: int
) -> int {
    mut prk = u8_buf(32)
    if hkdf_sha256_extract(salt, 0, len(salt), ikm, 0, len(ikm), prk, 0) != 32 {
        buf_fill(prk, 0)
        return -1
    }
    let res = hkdf_sha256_expand(prk, info, 0, len(info), okm_out, 0, okm_len)
    buf_fill(prk, 0)
    return res
}

// Combined RFC 5869 HKDF-SHA256 over full buffers returning lowercase hex string.
pub fn hkdf_sha256_hex(salt: u8_buf, ikm: u8_buf, info: u8_buf, okm_len: int) -> str {
    if okm_len <= 0 || okm_len > 8160 { return "" }
    mut okm = u8_buf(okm_len)
    if hkdf_sha256_bytes(salt, ikm, info, okm, okm_len) != okm_len {
        buf_fill(okm, 0)
        return ""
    }
    let s = crypto_bytes_to_hex(okm, 0, okm_len)
    buf_fill(okm, 0)
    return s
}

// RFC 2898 §5.2 PBKDF2-HMAC-SHA256 over full pass/salt buffers.
// Zeroizes intermediate U/T buffers before returning.
// Returns dk_len on success, or -1 on invalid arguments/bounds.
pub fn pbkdf2_hmac_sha256_bytes(
    pass: u8_buf, salt: u8_buf, iter: int,
    mut dk_out: u8_buf, dk_len: int
) -> int {
    if iter < 1 || dk_len < 0 || dk_len > len(dk_out) { return -1 }
    if dk_len == 0 { return 0 }
    let p_len = len(pass)
    let s_len = len(salt)

    // Precompute ipad and opad SHA-256 states once (2x fewer compressions, 0 inner-loop allocs).
    mut kblk = u8_buf(64)
    if p_len > 64 {
        if sha256_bytes(pass, 0, p_len, kblk, 0) != 32 { return -1 }
    } else if p_len > 0 {
        buf_copy(kblk, 0, pass, 0, p_len)
    }
    mut sc = _Sha256Scratch { k: i64_buf(64), w: i64_buf(64), tail: u8_buf(128) }
    mut ipad_h = i64_buf(8)
    mut opad_h = i64_buf(8)
    mut h = i64_buf(8)
    mut pad = u8_buf(64)
    sha256_init_k(sc.k)

    mut i = 0
    while i < 64 { pad[i] = (kblk[i] & 255) ^ 54; i += 1 }
    sha256_init_h(ipad_h)
    sha256_compress(ipad_h, pad, 0, sc.k, sc.w)

    i = 0
    while i < 64 { pad[i] = (kblk[i] & 255) ^ 92; i += 1 }
    sha256_init_h(opad_h)
    sha256_compress(opad_h, pad, 0, sc.k, sc.w)
    buf_fill(kblk, 0)
    buf_fill(pad, 0)

    let n_blocks = (dk_len + 31) / 32
    mut s_blk = u8_buf(s_len + 4)
    if s_len > 0 { buf_copy(s_blk, 0, salt, 0, s_len) }
    mut u_prev = u8_buf(32)
    mut u_cur = u8_buf(32)
    mut t_acc = u8_buf(32)
    mut inner_hash = u8_buf(32)
    mut written = 0
    mut bi = 1
    while bi <= n_blocks {
        s_blk[s_len] = (bi >> 24) & 255
        s_blk[s_len + 1] = (bi >> 16) & 255
        s_blk[s_len + 2] = (bi >> 8) & 255
        s_blk[s_len + 3] = bi & 255
        buf_copy(h, 0, ipad_h, 0, 8)
        mut pos = 0
        mut left = s_len + 4
        while left >= 64 {
            sha256_compress(h, s_blk, pos, sc.k, sc.w)
            pos += 64
            left -= 64
        }
        sha256_finalize_state(h, s_blk, pos, left, 64 + s_len + 4, sc)
        sha256_store_be(h, inner_hash, 0)
        buf_copy(h, 0, opad_h, 0, 8)
        sha256_finalize_state(h, inner_hash, 0, 32, 96, sc)
        sha256_store_be(h, u_prev, 0)
        buf_copy(t_acc, 0, u_prev, 0, 32)
        mut c = 2
        while c <= iter {
            buf_copy(h, 0, ipad_h, 0, 8)
            sha256_finalize_state(h, u_prev, 0, 32, 96, sc)
            sha256_store_be(h, inner_hash, 0)
            buf_copy(h, 0, opad_h, 0, 8)
            sha256_finalize_state(h, inner_hash, 0, 32, 96, sc)
            sha256_store_be(h, u_cur, 0)
            mut j = 0
            while j < 32 {
                let b_val = u_cur[j] & 255
                t_acc[j] = (t_acc[j] & 255) ^ b_val
                u_prev[j] = b_val
                j += 1
            }
            c += 1
        }
        mut take = dk_len - written
        if take > 32 { take = 32 }
        buf_copy(dk_out, written, t_acc, 0, take)
        written += take
        bi += 1
    }
    buf_fill(s_blk, 0)
    buf_fill(u_prev, 0)
    buf_fill(u_cur, 0)
    buf_fill(t_acc, 0)
    buf_fill(inner_hash, 0)
    buf_fill(sc.tail, 0)
    buf_fill(ipad_h, 0)
    buf_fill(opad_h, 0)
    buf_fill(h, 0)
    return dk_len
}

// RFC 2898 §5.2 PBKDF2-HMAC-SHA256 convenience wrapper returning lowercase hex.
pub fn pbkdf2_hmac_sha256_hex(pass: str, salt: str, iter: int, dk_len: int) -> str {
    if dk_len <= 0 { return "" }
    let pn = len(pass)
    let sn = len(salt)
    mut pb = u8_buf(pn)
    mut sb = u8_buf(sn)
    if pn > 0 { let _wp = u8_write_str(pb, 0, pass) }
    if sn > 0 { let _ws = u8_write_str(sb, 0, salt) }
    mut dk = u8_buf(dk_len)
    let rc = pbkdf2_hmac_sha256_bytes(pb, sb, iter, dk, dk_len)
    buf_fill(pb, 0)
    if rc != dk_len {
        buf_fill(dk, 0)
        return ""
    }
    let res = crypto_bytes_to_hex(dk, 0, dk_len)
    buf_fill(dk, 0)
    return res
}
