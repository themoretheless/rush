// RFC 1951 Deflate Decompressor (Stored, Fixed & Dynamic Huffman)

pub fn compress_err() -> int { return -117 }

struct InflateWork {
    len_cnt: i64_buf,
    len_sym: i64_buf,
    dist_cnt: i64_buf,
    dist_sym: i64_buf,
    lens: i64_buf,
    offs: i64_buf,
    cl_order: i64_buf,
    l_base: i64_buf,
    l_ext: i64_buf,
    d_base: i64_buf,
    d_ext: i64_buf,
    bs: i64_buf
}

fn compress_inflate_work_new(src_off: int, src_end: int) -> InflateWork {
    mut cl = i64_buf(19)
    cl[0] = 16; cl[1] = 17; cl[2] = 18; cl[3] = 0; cl[4] = 8
    cl[5] = 7; cl[6] = 9; cl[7] = 6; cl[8] = 10; cl[9] = 5
    cl[10] = 11; cl[11] = 4; cl[12] = 12; cl[13] = 3; cl[14] = 13
    cl[15] = 2; cl[16] = 14; cl[17] = 1; cl[18] = 15

    mut lb = i64_buf(29)
    lb[0] = 3; lb[1] = 4; lb[2] = 5; lb[3] = 6; lb[4] = 7
    lb[5] = 8; lb[6] = 9; lb[7] = 10; lb[8] = 11; lb[9] = 13
    lb[10] = 15; lb[11] = 17; lb[12] = 19; lb[13] = 23; lb[14] = 27
    lb[15] = 31; lb[16] = 35; lb[17] = 43; lb[18] = 51; lb[19] = 59
    lb[20] = 67; lb[21] = 83; lb[22] = 99; lb[23] = 115; lb[24] = 131
    lb[25] = 163; lb[26] = 195; lb[27] = 227; lb[28] = 258

    mut le = i64_buf(29)
    le[0] = 0; le[1] = 0; le[2] = 0; le[3] = 0; le[4] = 0
    le[5] = 0; le[6] = 0; le[7] = 0; le[8] = 1; le[9] = 1
    le[10] = 1; le[11] = 1; le[12] = 2; le[13] = 2; le[14] = 2
    le[15] = 2; le[16] = 3; le[17] = 3; le[18] = 3; le[19] = 3
    le[20] = 4; le[21] = 4; le[22] = 4; le[23] = 4; le[24] = 5
    le[25] = 5; le[26] = 5; le[27] = 5; le[28] = 0

    mut db = i64_buf(30)
    db[0] = 1; db[1] = 2; db[2] = 3; db[3] = 4; db[4] = 5
    db[5] = 7; db[6] = 9; db[7] = 13; db[8] = 17; db[9] = 25
    db[10] = 33; db[11] = 49; db[12] = 65; db[13] = 97; db[14] = 129
    db[15] = 193; db[16] = 257; db[17] = 385; db[18] = 513; db[19] = 769
    db[20] = 1025; db[21] = 1537; db[22] = 2049; db[23] = 3073; db[24] = 4097
    db[25] = 6145; db[26] = 8193; db[27] = 12289; db[28] = 16385; db[29] = 24577

    mut de = i64_buf(30)
    de[0] = 0; de[1] = 0; de[2] = 0; de[3] = 0; de[4] = 1
    de[5] = 1; de[6] = 2; de[7] = 2; de[8] = 3; de[9] = 3
    de[10] = 4; de[11] = 4; de[12] = 5; de[13] = 5; de[14] = 6
    de[15] = 6; de[16] = 7; de[17] = 7; de[18] = 8; de[19] = 8
    de[20] = 9; de[21] = 9; de[22] = 10; de[23] = 10; de[24] = 11
    de[25] = 11; de[26] = 12; de[27] = 12; de[28] = 13; de[29] = 13

    mut bs = i64_buf(4)
    bs[0] = src_off
    bs[1] = 0
    bs[2] = 0
    bs[3] = src_end

    return InflateWork {
        len_cnt: i64_buf(16),
        len_sym: i64_buf(320),
        dist_cnt: i64_buf(16),
        dist_sym: i64_buf(32),
        lens: i64_buf(320),
        offs: i64_buf(16),
        cl_order: cl,
        l_base: lb,
        l_ext: le,
        d_base: db,
        d_ext: de,
        bs: bs
    }
}

fn compress_inf_bits(src: u8_buf, mut bs: i64_buf, need: int) -> int {
    if need == 0 { return 0 }
    mut val = bs[1]
    mut cnt = bs[2]
    mut p = bs[0]
    let end = bs[3]
    while cnt < need {
        if p >= end { return -1 }
        val = val + ((src[p] & 255) << cnt)
        p += 1
        cnt += 8
    }
    let out = val & ((1 << need) - 1)
    bs[1] = val >> need
    bs[2] = cnt - need
    bs[0] = p
    return out
}

fn compress_inf_align(mut bs: i64_buf) -> int {
    bs[1] = 0
    bs[2] = 0
    return 0
}

fn compress_inf_construct_off(
    mut count: i64_buf,
    mut symbol: i64_buf,
    mut offs: i64_buf,
    lengths: i64_buf,
    l_off: int,
    n: int
) -> int {
    buf_fill(count, 0)
    mut s = 0
    while s < n {
        let lv = lengths[l_off + s]
        if lv < 0 || lv > 15 { return -1 }
        count[lv] = count[lv] + 1
        s += 1
    }
    if count[0] == n { return 0 }
    mut left = 1
    mut l = 1
    while l <= 15 {
        left = left << 1
        left -= count[l]
        if left < 0 { return -1 }
        l += 1
    }
    offs[1] = 0
    l = 1
    while l < 15 {
        offs[l + 1] = offs[l] + count[l]
        l += 1
    }
    s = 0
    while s < n {
        let lv = lengths[l_off + s]
        if lv != 0 {
            symbol[offs[lv]] = s
            offs[lv] = offs[lv] + 1
        }
        s += 1
    }
    return left
}

// Is a set of codes unusable? RFC 1951 wants every bit pattern to mean
// something and allows one exception: a single code, one bit long. zlib draws
// the same line, so a stream means the same on both sides.
fn compress_inf_gap(left: int, count: i64_buf, n: int) -> int {
    if left < 0 { return 1 }
    if left > 0 && count[0] + count[1] != n { return 1 }
    return 0
}

fn compress_inf_decode(src: u8_buf, mut bs: i64_buf, count: i64_buf, symbol: i64_buf) -> int {
    mut val = bs[1]
    mut cnt = bs[2]
    mut p = bs[0]
    let end = bs[3]
    mut code = 0
    mut first = 0
    mut index = 0
    mut l = 1
    while l <= 15 {
        if cnt == 0 {
            if p >= end { return -1 }
            val = src[p] & 255
            p += 1
            cnt = 8
        }
        code = code + (val & 1)
        val = val >> 1
        cnt -= 1
        let c = count[l]
        if code - c < first {
            bs[0] = p
            bs[1] = val
            bs[2] = cnt
            return symbol[index + (code - first)]
        }
        index += c
        first = (first + c) << 1
        code = code << 1
        l += 1
    }
    return -1
}

fn compress_inf_codes(
    src: u8_buf,
    mut dst: u8_buf,
    dst_off: int,
    out_pos: int,
    max_out: int,
    mut w: InflateWork
) -> int {
    mut op = out_pos
    while 1 {
        let sym = compress_inf_decode(src, w.bs, w.len_cnt, w.len_sym)
        if sym < 0 { return compress_err() }
        if sym < 256 {
            if op >= max_out { return compress_err() }
            dst[op] = sym
            op += 1
        } else if sym == 256 {
            return op
        } else {
            let lidx = sym - 257
            if lidx < 0 || lidx >= 29 { return compress_err() }
            let eb = compress_inf_bits(src, w.bs, w.l_ext[lidx])
            if eb < 0 { return compress_err() }
            let length = w.l_base[lidx] + eb
            let dsym = compress_inf_decode(src, w.bs, w.dist_cnt, w.dist_sym)
            if dsym < 0 || dsym >= 30 { return compress_err() }
            let db = compress_inf_bits(src, w.bs, w.d_ext[dsym])
            if db < 0 { return compress_err() }
            let dist = w.d_base[dsym] + db
            if dist <= 0 || dist > op - dst_off || op + length > max_out {
                return compress_err()
            }
            if dist >= length {
                buf_copy(dst, op, dst, op - dist, length)
                op += length
            } else {
                mut k = 0
                while k < length {
                    dst[op] = dst[op - dist]
                    op += 1
                    k += 1
                }
            }
        }
    }
    return op
}

pub fn inflate_raw_into(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int,
    max_out: int,
    mut out_end_pos: i64_buf
) -> int {
    if n <= 0 || off < 0 || off > len(src) || n > len(src) - off { return compress_err() }
    if dst_off < 0 || max_out < 0 || dst_off > len(dst) || len(out_end_pos) < 1 { return compress_err() }
    mut cap = len(dst)
    if max_out < cap - dst_off { cap = dst_off + max_out }
    mut w = compress_inflate_work_new(off, off + n)
    mut op = dst_off
    mut last = 0
    while last == 0 {
        last = compress_inf_bits(src, w.bs, 1)
        if last < 0 { return compress_err() }
        let btype = compress_inf_bits(src, w.bs, 2)
        if btype < 0 { return compress_err() }
        if btype == 0 {
            let _al = compress_inf_align(w.bs)
            let p = w.bs[0]
            if p + 4 > w.bs[3] { return compress_err() }
            let blen = (src[p] & 255) + ((src[p + 1] & 255) << 8)
            let nlen = (src[p + 2] & 255) + ((src[p + 3] & 255) << 8)
            if blen != ((nlen ^ 65535) & 65535) { return compress_err() }
            let dp = p + 4
            if dp + blen > w.bs[3] || op + blen > cap { return compress_err() }
            if blen > 0 {
                buf_copy(dst, op, src, dp, blen)
                op += blen
            }
            w.bs[0] = dp + blen
        } else if btype == 1 {
            mut i = 0
            while i < 144 { w.lens[i] = 8; i += 1 }
            while i < 256 { w.lens[i] = 9; i += 1 }
            while i < 280 { w.lens[i] = 7; i += 1 }
            while i < 288 { w.lens[i] = 8; i += 1 }
            if compress_inf_construct_off(w.len_cnt, w.len_sym, w.offs, w.lens, 0, 288) < 0 {
                return compress_err()
            }
            i = 0
            while i < 30 { w.lens[i] = 5; i += 1 }
            if compress_inf_construct_off(w.dist_cnt, w.dist_sym, w.offs, w.lens, 0, 30) < 0 {
                return compress_err()
            }
            op = compress_inf_codes(src, dst, dst_off, op, cap, w)
            if op < 0 { return compress_err() }
        } else if btype == 2 {
            let hl = compress_inf_bits(src, w.bs, 5)
            let hd = compress_inf_bits(src, w.bs, 5)
            let hc = compress_inf_bits(src, w.bs, 4)
            if hl < 0 || hd < 0 || hc < 0 { return compress_err() }
            let nlen = hl + 257
            let ndist = hd + 1
            let ncode = hc + 4
            if nlen > 286 || ndist > 30 || ncode > 19 { return compress_err() }
            mut idx = 0
            while idx < ncode {
                let cv = compress_inf_bits(src, w.bs, 3)
                if cv < 0 { return compress_err() }
                w.lens[w.cl_order[idx]] = cv
                idx += 1
            }
            while idx < 19 {
                w.lens[w.cl_order[idx]] = 0
                idx += 1
            }
            if compress_inf_construct_off(w.len_cnt, w.len_sym, w.offs, w.lens, 0, 19) != 0 {
                return compress_err()
            }
            let total = nlen + ndist
            idx = 0
            while idx < total {
                let sym = compress_inf_decode(src, w.bs, w.len_cnt, w.len_sym)
                if sym < 0 { return compress_err() }
                if sym < 16 {
                    w.lens[idx] = sym
                    idx += 1
                } else {
                    mut fill = 0
                    mut rep = 0
                    if sym == 16 {
                        if idx == 0 { return compress_err() }
                        fill = w.lens[idx - 1]
                        let ex = compress_inf_bits(src, w.bs, 2)
                        if ex < 0 { return compress_err() }
                        rep = 3 + ex
                    } else if sym == 17 {
                        let ex = compress_inf_bits(src, w.bs, 3)
                        if ex < 0 { return compress_err() }
                        rep = 3 + ex
                    } else if sym == 18 {
                        let ex = compress_inf_bits(src, w.bs, 7)
                        if ex < 0 { return compress_err() }
                        rep = 11 + ex
                    } else {
                        return compress_err()
                    }
                    if idx + rep > total { return compress_err() }
                    mut k = 0
                    while k < rep {
                        w.lens[idx] = fill
                        idx += 1
                        k += 1
                    }
                }
            }
            if w.lens[256] == 0 { return compress_err() }
            // Without a code for "end of block" the block could not end
            if w.lens[256] == 0 { return compress_err() }
            let left_len = compress_inf_construct_off(w.len_cnt, w.len_sym, w.offs, w.lens, 0, nlen)
            if compress_inf_gap(left_len, w.len_cnt, nlen) != 0 { return compress_err() }
            let left_dist = compress_inf_construct_off(w.dist_cnt, w.dist_sym, w.offs, w.lens, nlen, ndist)
            if compress_inf_gap(left_dist, w.dist_cnt, ndist) != 0 { return compress_err() }
            op = compress_inf_codes(src, dst, dst_off, op, cap, w)
            if op < 0 { return compress_err() }
        } else {
            return compress_err()
        }
    }
    out_end_pos[0] = w.bs[0]
    return op - dst_off
}

pub fn inflate_raw(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    max_out: int
) -> int {
    mut ep = i64_buf(2)
    return inflate_raw_into(src, off, n, dst, 0, max_out, ep)
}

