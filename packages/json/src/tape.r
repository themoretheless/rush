// ---------------------------------------------------------------------------
// 1. Zero-Allocation Flat Tape DOM (JsonTape)
// ---------------------------------------------------------------------------

struct JsonTape {
    kinds: u8_buf,
    a: i64_buf,
    b: i64_buf,
    floats: f64_buf,
    scratch: u8_buf,
    stack: i64_buf,
    modes: u8_buf,
    counts: i64_buf,
    // meta[0]=len, meta[1]=float_len, meta[2]=scratch_len, meta[3]=err, meta[4]=err_pos
    meta: i64_buf,
    tmp: i64_buf,
    f_tmp: f64_buf,
    cap: int,
    float_cap: int,
    scratch_cap: int,
    max_depth: int
}

pub fn json_tape_new(node_cap: int, float_cap: int, scratch_cap: int, max_depth: int) -> JsonTape {
    return JsonTape {
        kinds: u8_buf(node_cap),
        a: i64_buf(node_cap),
        b: i64_buf(node_cap),
        floats: f64_buf(float_cap),
        scratch: u8_buf(scratch_cap),
        stack: i64_buf(max_depth),
        modes: u8_buf(max_depth),
        counts: i64_buf(max_depth),
        meta: i64_buf(8),
        tmp: i64_buf(4),
        f_tmp: f64_buf(2),
        cap: node_cap,
        float_cap: float_cap,
        scratch_cap: scratch_cap,
        max_depth: max_depth
    }
}

pub fn json_tape_reset(mut t: JsonTape) -> int {
    t.meta[0] = 0
    t.meta[1] = 0
    t.meta[2] = 0
    t.meta[3] = 0
    t.meta[4] = 0
    return 0
}

pub fn json_tape_len(t: JsonTape) -> int { return t.meta[0] }
pub fn json_tape_err(t: JsonTape) -> int { return t.meta[3] }
pub fn json_tape_err_pos(t: JsonTape) -> int { return t.meta[4] }
pub fn json_tape_kind(t: JsonTape, idx: int) -> int { return t.kinds[idx] }
pub fn json_tape_i64(t: JsonTape, idx: int) -> int { return t.a[idx] }

pub fn json_tape_f64(t: JsonTape, idx: int) -> float {
    let k = t.kinds[idx]
    if k == 5 { return t.floats[t.a[idx]] }
    if k == 4 { return float(t.a[idx]) }
    return 0.0
}

pub fn json_tape_bool(t: JsonTape, idx: int) -> int {
    if t.kinds[idx] == 3 { return 1 }
    return 0
}

pub fn json_tape_next(t: JsonTape, idx: int) -> int {
    let k = t.kinds[idx]
    if k == 8 || k == 10 { return t.a[idx] + 1 }
    return idx + 1
}

pub fn json_tape_str_eq(src: u8_buf, t: JsonTape, idx: int, target: str) -> int {
    let k = t.kinds[idx]
    let off = t.a[idx]
    let slen = t.b[idx]
    if k == 6 { return u8_eq(src, off, slen, target) }
    if k == 7 { return u8_eq(t.scratch, off, slen, target) }
    return 0
}

pub fn json_tape_copy_str(src: u8_buf, t: JsonTape, idx: int, mut dst: u8_buf, dst_off: int) -> int {
    let k = t.kinds[idx]
    let off = t.a[idx]
    let slen = t.b[idx]
    if k == 6 { return buf_copy(dst, dst_off, src, off, slen) }
    if k == 7 { return buf_copy(dst, dst_off, t.scratch, off, slen) }
    return 0
}

pub fn json_tape_obj_get(src: u8_buf, t: JsonTape, obj_idx: int, key: str) -> int {
    if t.kinds[obj_idx] != 8 { return -1 }
    let end_idx = t.a[obj_idx]
    mut cur = obj_idx + 1
    while cur < end_idx {
        if json_tape_str_eq(src, t, cur, key) != 0 {
            return cur + 1
        }
        cur = json_tape_next(t, cur + 1)
    }
    return -1
}

pub fn json_tape_arr_get(t: JsonTape, arr_idx: int, elem_i: int) -> int {
    if t.kinds[arr_idx] != 10 || elem_i < 0 { return -1 }
    let end_idx = t.a[arr_idx]
    mut cur = arr_idx + 1
    mut n = 0
    while cur < end_idx {
        if n == elem_i { return cur }
        cur = json_tape_next(t, cur)
        n += 1
    }
    return -1
}

fn json_tape_emit(mut t: JsonTape, k: int, va: int, vb: int) -> int {
    let n = t.meta[0]
    if n >= t.cap {
        t.meta[3] = 8
        return -1
    }
    t.kinds[n] = k
    t.a[n] = va
    t.b[n] = vb
    t.meta[0] = n + 1
    return n
}

fn json_tape_parse_str_safe(src: u8_buf, p0: int, end: int, mut t: JsonTape, mut pair_out: i64_buf) -> int {
    let q = json_scan_str_fast(src, p0 + 1, end)
    if q >= 0 {
        let idx = json_tape_emit(t, 6, p0 + 1, q - (p0 + 1))
        if idx < 0 { t.meta[4] = p0; return -1 }
        return q + 1
    }
    if q == -1 {
        t.meta[3] = 4
        t.meta[4] = p0
        return -1
    }
    let soff = t.meta[2]
    let err = json_unescape_into(src, p0 + 1, end, t.scratch, soff, t.scratch_cap, pair_out)
    if err != 0 {
        t.meta[3] = err
        t.meta[4] = pair_out[0]
        return -1
    }
    let new_soff = pair_out[1]
    t.meta[2] = new_soff
    let idx = json_tape_emit(t, 7, soff, new_soff - soff)
    if idx < 0 { t.meta[4] = p0; return -1 }
    return pair_out[0]
}

// Iterative RFC 8259 parser into pre-allocated JsonTape (zero heap allocations).
pub fn json_parse_tape(src: u8_buf, start: int, end: int, mut t: JsonTape) -> int {
    json_tape_reset(t)
    mut p = json_skip_ws(src, start, end)
    if p >= end {
        t.meta[3] = 1
        t.meta[4] = p
        return 1
    }

    // state: 0 = expect root/elem value, 1 = expect key or '}', 2 = expect ',' or '}' / ']'
    mut depth = 0
    mut state = 0

    while 1 {
        if state == 1 {
            // Inside object expecting first key or '}' (after opening '{')
            p = json_skip_ws(src, p, end)
            if p >= end { t.meta[3] = 1; t.meta[4] = p; return 1 }
            let ch = src[p]
            if ch == 125 {
                let top = t.stack[depth - 1]
                let end_idx = json_tape_emit(t, 9, top, t.counts[depth - 1])
                if end_idx < 0 { t.meta[4] = p; return t.meta[3] }
                t.a[top] = end_idx
                t.b[top] = t.counts[depth - 1]
                p += 1
                depth -= 1
                if depth == 0 {
                    p = json_skip_ws(src, p, end)
                    if p != end { t.meta[3] = 7; t.meta[4] = p; return 7 }
                    return 0
                }
                state = 2
            } else {
                if ch != 34 { t.meta[3] = 2; t.meta[4] = p; return 2 }
                p = json_tape_parse_str_safe(src, p, end, t, t.tmp)
                if p < 0 { return t.meta[3] }
                p = json_skip_ws(src, p, end)
                if p >= end || src[p] != 58 { t.meta[3] = 2; t.meta[4] = p; return 2 }
                p = json_skip_ws(src, p + 1, end)
                t.counts[depth - 1] = t.counts[depth - 1] + 1
                state = 0
            }
        } else if state == 3 {
            // Inside object after ',': '}' is FORBIDDEN (no trailing commas!)
            p = json_skip_ws(src, p, end)
            if p >= end { t.meta[3] = 1; t.meta[4] = p; return 1 }
            if src[p] != 34 { t.meta[3] = 2; t.meta[4] = p; return 2 }
            p = json_tape_parse_str_safe(src, p, end, t, t.tmp)
            if p < 0 { return t.meta[3] }
            p = json_skip_ws(src, p, end)
            if p >= end || src[p] != 58 { t.meta[3] = 2; t.meta[4] = p; return 2 }
            p = json_skip_ws(src, p + 1, end)
            t.counts[depth - 1] = t.counts[depth - 1] + 1
            state = 0
        } else if state == 2 {
            // After a value inside an object or array: expect ',' or closing '}' / ']'
            p = json_skip_ws(src, p, end)
            if p >= end { t.meta[3] = 1; t.meta[4] = p; return 1 }
            let ch = src[p]
            let mode = t.modes[depth - 1]
            if ch == 44 {
                p += 1
                if mode == 1 {
                    state = 3
                } else {
                    p = json_skip_ws(src, p, end)
                    if p < end && src[p] == 93 {
                        t.meta[3] = 2
                        t.meta[4] = p
                        return 2
                    }
                    state = 0
                }
            } else if mode == 1 && ch == 125 {
                let top = t.stack[depth - 1]
                let cnt = t.counts[depth - 1]
                let end_idx = json_tape_emit(t, 9, top, cnt)
                if end_idx < 0 { t.meta[4] = p; return t.meta[3] }
                t.a[top] = end_idx
                t.b[top] = cnt
                p += 1
                depth -= 1
                if depth == 0 {
                    p = json_skip_ws(src, p, end)
                    if p != end { t.meta[3] = 7; t.meta[4] = p; return 7 }
                    return 0
                }
                state = 2
            } else if mode == 2 && ch == 93 {
                let top = t.stack[depth - 1]
                let cnt = t.counts[depth - 1]
                let end_idx = json_tape_emit(t, 11, top, cnt)
                if end_idx < 0 { t.meta[4] = p; return t.meta[3] }
                t.a[top] = end_idx
                t.b[top] = cnt
                p += 1
                depth -= 1
                if depth == 0 {
                    p = json_skip_ws(src, p, end)
                    if p != end { t.meta[3] = 7; t.meta[4] = p; return 7 }
                    return 0
                }
                state = 2
            } else {
                t.meta[3] = 2
                t.meta[4] = p
                return 2
            }
        } else {
            // state == 0: expect a JSON value at p
            p = json_skip_ws(src, p, end)
            if p >= end { t.meta[3] = 1; t.meta[4] = p; return 1 }
            let ch = src[p]

            if ch == 123 {
                if depth >= t.max_depth { t.meta[3] = 6; t.meta[4] = p; return 6 }
                if depth > 0 && t.modes[depth - 1] == 2 {
                    t.counts[depth - 1] = t.counts[depth - 1] + 1
                }
                let open_idx = json_tape_emit(t, 8, 0, 0)
                if open_idx < 0 { t.meta[4] = p; return t.meta[3] }
                t.stack[depth] = open_idx
                t.modes[depth] = 1
                t.counts[depth] = 0
                depth += 1
                p += 1
                state = 1
            } else if ch == 91 {
                if depth >= t.max_depth { t.meta[3] = 6; t.meta[4] = p; return 6 }
                if depth > 0 && t.modes[depth - 1] == 2 {
                    t.counts[depth - 1] = t.counts[depth - 1] + 1
                }
                let open_idx = json_tape_emit(t, 10, 0, 0)
                if open_idx < 0 { t.meta[4] = p; return t.meta[3] }
                t.stack[depth] = open_idx
                t.modes[depth] = 2
                t.counts[depth] = 0
                depth += 1
                p = json_skip_ws(src, p + 1, end)
                if p < end && src[p] == 93 {
                    let end_idx = json_tape_emit(t, 11, open_idx, 0)
                    if end_idx < 0 { t.meta[4] = p; return t.meta[3] }
                    t.a[open_idx] = end_idx
                    t.b[open_idx] = 0
                    p += 1
                    depth -= 1
                    if depth == 0 {
                        p = json_skip_ws(src, p, end)
                        if p != end { t.meta[3] = 7; t.meta[4] = p; return 7 }
                        return 0
                    }
                    state = 2
                } else {
                    state = 0
                }
            } else {
                // Scalar value
                if depth > 0 && t.modes[depth - 1] == 2 {
                    t.counts[depth - 1] = t.counts[depth - 1] + 1
                }
                if ch == 34 {
                    p = json_tape_parse_str_safe(src, p, end, t, t.tmp)
                    if p < 0 { return t.meta[3] }
                } else if ch == 116 {
                    if p + 4 > end || u8_le(src, p, 4) != 1702195828 {
                        t.meta[3] = 2; t.meta[4] = p; return 2
                    }
                    if json_tape_emit(t, 3, 1, 0) < 0 { t.meta[4] = p; return t.meta[3] }
                    p += 4
                } else if ch == 102 {
                    if p + 5 > end || u8_le(src, p, 4) != 1936482662 || src[p + 4] != 101 {
                        t.meta[3] = 2; t.meta[4] = p; return 2
                    }
                    if json_tape_emit(t, 2, 0, 0) < 0 { t.meta[4] = p; return t.meta[3] }
                    p += 5
                } else if ch == 110 {
                    if p + 4 > end || u8_le(src, p, 4) != 1819047278 {
                        t.meta[3] = 2; t.meta[4] = p; return 2
                    }
                    if json_tape_emit(t, 1, 0, 0) < 0 { t.meta[4] = p; return t.meta[3] }
                    p += 4
                } else if ch == 45 || (ch >= 48 && ch <= 57) {
                    let nerr = json_parse_num(src, p, end, t.tmp, t.f_tmp)
                    if nerr != 0 {
                        t.meta[3] = nerr
                        t.meta[4] = t.tmp[0]
                        return nerr
                    }
                    p = t.tmp[0]
                    if t.tmp[1] == 4 {
                        if json_tape_emit(t, 4, t.tmp[2], 0) < 0 { t.meta[4] = p; return t.meta[3] }
                    } else {
                        let fi = t.meta[1]
                        if fi >= t.float_cap { t.meta[3] = 8; t.meta[4] = p; return 8 }
                        t.floats[fi] = t.f_tmp[0]
                        t.meta[1] = fi + 1
                        if json_tape_emit(t, 5, fi, 0) < 0 { t.meta[4] = p; return t.meta[3] }
                    }
                } else {
                    t.meta[3] = 2
                    t.meta[4] = p
                    return 2
                }

                if depth == 0 {
                    p = json_skip_ws(src, p, end)
                    if p != end { t.meta[3] = 7; t.meta[4] = p; return 7 }
                    return 0
                }
                state = 2
            }
        }
    }
    return 0
}

