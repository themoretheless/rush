// RFC 1950/1951 Deflate Encoder (LZ77 + Fixed Huffman) & Decoder

pub fn deflate_decode(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    max_out: int
) -> int {
    if n <= 0 || off < 0 || off + n > len(src) { return compress_err() }
    if n >= 6 {
        let cmf = src[off] & 255
        let flg = src[off + 1] & 255
        if (cmf & 15) == 8 && ((cmf << 8) + flg) % 31 == 0 {
            if (flg & 32) != 0 { return compress_err() }
            let data_end = off + n - 4
            if off + 2 >= data_end { return compress_err() }
            let dec = inflate_raw(src, off + 2, data_end - (off + 2), dst, max_out)
            if dec < 0 { return compress_err() }
            let exp_a = ((src[data_end] & 255) << 24)
                + ((src[data_end + 1] & 255) << 16)
                + ((src[data_end + 2] & 255) << 8)
                + (src[data_end + 3] & 255)
            if adler32(dst, 0, dec) != exp_a { return compress_err() }
            return dec
        }
    }
    return inflate_raw(src, off, n, dst, max_out)
}


// --- Real Pure-Rush RFC 1951/1952/1950 LZ77 + Fixed Huffman Encoder ---

fn compress_bw_put(mut dst: u8_buf, mut bw: i64_buf, bits: int, nbits: int) -> int {
    if nbits <= 0 { return 0 }
    mut vb = bw[1] + ((bits & ((1 << nbits) - 1)) << bw[2])
    mut vc = bw[2] + nbits
    mut p = bw[0]
    let cap = bw[3]
    while vc >= 8 {
        if p >= cap { return compress_err_cap() }
        dst[p] = vb & 255
        p += 1
        vb = vb >> 8
        vc -= 8
    }
    bw[0] = p
    bw[1] = vb
    bw[2] = vc
    return 0
}

fn compress_bw_flush(mut dst: u8_buf, mut bw: i64_buf) -> int {
    if bw[2] > 0 {
        if bw[0] >= bw[3] { return compress_err_cap() }
        dst[bw[0]] = bw[1] & 255
        bw[0] = bw[0] + 1
        bw[1] = 0
        bw[2] = 0
    }
    return 0
}

fn compress_rev_bits(v: int, n: int) -> int {
    mut r = 0
    mut x = v
    mut i = 0
    while i < n {
        r = (r << 1) + (x & 1)
        x = x >> 1
        i += 1
    }
    return r
}

fn compress_emit_fixed_lit(mut dst: u8_buf, mut bw: i64_buf, sym: int) -> int {
    if sym <= 143 {
        return compress_bw_put(dst, bw, compress_rev_bits(48 + sym, 8), 8)
    }
    if sym <= 255 {
        return compress_bw_put(dst, bw, compress_rev_bits(400 + sym - 144, 9), 9)
    }
    if sym <= 279 {
        return compress_bw_put(dst, bw, compress_rev_bits(sym - 256, 7), 7)
    }
    return compress_bw_put(dst, bw, compress_rev_bits(192 + sym - 280, 8), 8)
}

fn compress_lz_hash3(src: u8_buf, off: int, pos: int) -> int {
    let a = src[off + pos] & 255
    let b = src[off + pos + 1] & 255
    let c = src[off + pos + 2] & 255
    return ((a << 4) ^ (b << 1) ^ c) & 4095
}

pub fn deflate_raw_encode(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int
) -> int {
    if n < 0 || off < 0 || off + n > len(src) { return compress_err_cap() }
    if dst_off < 0 || dst_off >= len(dst) { return compress_err_cap() }
    mut bw = i64_buf(4)
    bw[0] = dst_off
    bw[1] = 0
    bw[2] = 0
    bw[3] = len(dst)

    // BFINAL=1, BTYPE=01 (Fixed Huffman) -> LSB-first bits: 1 + (1 << 1) = 3
    if compress_bw_put(dst, bw, 3, 3) < 0 { return compress_err_cap() }

    if n > 0 {
        mut head = i64_buf(4096)
        mut prev = i64_buf(32768)
        buf_fill(head, -1)
        buf_fill(prev, -1)

        mut w = compress_inflate_work_new(0, 0)
        mut pos = 0
        while pos < n {
            mut best_len = 0
            mut best_dist = 0
            if pos + 3 <= n {
                let h = compress_lz_hash3(src, off, pos)
                mut cand = head[h]
                prev[pos & 32767] = cand
                head[h] = pos
                mut max_m = n - pos
                if max_m > 258 { max_m = 258 }
                mut steps = 0
                while cand >= 0 && (pos - cand) <= 32768 && steps < 32 {
                    let dist = pos - cand
                    if dist >= 1 {
                        if src[off + cand] == src[off + pos] &&
                           src[off + cand + 1] == src[off + pos + 1] &&
                           src[off + cand + 2] == src[off + pos + 2] {
                            mut ml = 3
                            while ml < max_m && src[off + cand + ml] == src[off + pos + ml] {
                                ml += 1
                            }
                            if ml > best_len {
                                best_len = ml
                                best_dist = dist
                                if best_len == 258 { break }
                            }
                        }
                    }
                    cand = prev[cand & 32767]
                    steps += 1
                }
            }

            if best_len >= 3 {
                mut lidx = 28
                if best_len < 258 {
                    lidx = 27
                    while lidx > 0 && best_len < w.l_base[lidx] { lidx -= 1 }
                }
                if compress_emit_fixed_lit(dst, bw, 257 + lidx) < 0 { return compress_err_cap() }
                let lext = w.l_ext[lidx]
                if lext > 0 {
                    if compress_bw_put(dst, bw, best_len - w.l_base[lidx], lext) < 0 { return compress_err_cap() }
                }
                mut didx = 29
                while didx > 0 && best_dist < w.d_base[didx] { didx -= 1 }
                if compress_bw_put(dst, bw, compress_rev_bits(didx, 5), 5) < 0 { return compress_err_cap() }
                let dext = w.d_ext[didx]
                if dext > 0 {
                    if compress_bw_put(dst, bw, best_dist - w.d_base[didx], dext) < 0 { return compress_err_cap() }
                }

                mut k = 1
                while k < best_len {
                    let np = pos + k
                    if np + 3 <= n {
                        let hk = compress_lz_hash3(src, off, np)
                        prev[np & 32767] = head[hk]
                        head[hk] = np
                    }
                    k += 1
                }
                pos += best_len
            } else {
                if compress_emit_fixed_lit(dst, bw, src[off + pos] & 255) < 0 { return compress_err_cap() }
                pos += 1
            }
        }
    }

    if compress_emit_fixed_lit(dst, bw, 256) < 0 { return compress_err_cap() }
    if compress_bw_flush(dst, bw) < 0 { return compress_err_cap() }
    return bw[0] - dst_off
}


pub fn deflate_encode(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int
) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off { return compress_err_cap() }
    if dst_off < 0 || dst_off > len(dst) || len(dst) - dst_off < 6 { return compress_err_cap() }
    mut p = dst_off
    dst[p] = 120; dst[p + 1] = 156 // CMF=0x78, FLG=0x9C (0x789C % 31 == 0)
    p += 2
    let dl = deflate_raw_encode(src, off, n, dst, p)
    if dl < 0 { return dl }
    p += dl
    if p + 4 > len(dst) { return compress_err_cap() }
    let ad = adler32(src, off, n)
    dst[p] = (ad >> 24) & 255
    dst[p + 1] = (ad >> 16) & 255
    dst[p + 2] = (ad >> 8) & 255
    dst[p + 3] = ad & 255
    return (p + 4) - dst_off
}

