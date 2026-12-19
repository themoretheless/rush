// ---------------------------------------------------------------------------
// 2. Zero-Allocation On-Demand Pull Reader (JsonReader)
// ---------------------------------------------------------------------------

struct JsonReader {
    // pos[0]=cur, pos[1]=end, pos[2]=err,
    // pos[3]=last_str_off, pos[4]=last_str_len, pos[5]=last_str_in_scratch,
    // pos[6]=last_i64
    pos: i64_buf,
    tmp: i64_buf,
    fval: f64_buf,
    scratch: u8_buf,
    modes: u8_buf,
    scratch_cap: int,
    max_depth: int
}

pub fn jr_new(scratch_cap: int, max_depth: int) -> JsonReader {
    return JsonReader {
        pos: i64_buf(8),
        tmp: i64_buf(4),
        fval: f64_buf(2),
        scratch: u8_buf(scratch_cap),
        modes: u8_buf(max_depth),
        scratch_cap: scratch_cap,
        max_depth: max_depth
    }
}

pub fn jr_reset(mut r: JsonReader, start: int, end: int) -> int {
    r.pos[0] = start
    r.pos[1] = end
    r.pos[2] = 0
    r.pos[3] = 0
    r.pos[4] = 0
    r.pos[5] = 0
    r.pos[6] = 0
    return 0
}

pub fn jr_err(r: JsonReader) -> int { return r.pos[2] }
pub fn jr_pos(r: JsonReader) -> int { return r.pos[0] }
pub fn jr_last_str_off(r: JsonReader) -> int { return r.pos[3] }
pub fn jr_last_str_len(r: JsonReader) -> int { return r.pos[4] }
pub fn jr_last_str_in_scratch(r: JsonReader) -> int { return r.pos[5] }

pub fn jr_peek_kind(src: u8_buf, mut r: JsonReader) -> int {
    let p = json_skip_ws(src, r.pos[0], r.pos[1])
    r.pos[0] = p
    if p >= r.pos[1] { return 0 }
    let c = src[p]
    if c == 123 { return 8 }
    if c == 91 { return 10 }
    if c == 34 { return 6 }
    if c == 116 { return 3 }
    if c == 102 { return 2 }
    if c == 110 { return 1 }
    if c == 45 || (c >= 48 && c <= 57) { return 4 }
    return -1
}

pub fn jr_begin_obj(src: u8_buf, mut r: JsonReader) -> int {
    let p = json_skip_ws(src, r.pos[0], r.pos[1])
    if p >= r.pos[1] || src[p] != 123 {
        r.pos[0] = p
        r.pos[2] = 2
        return 0
    }
    r.pos[0] = p + 1
    return 1
}

// Reads next object key.
// Pass first = 1 on first call after jr_begin_obj, first = 0 afterwards.
// Returns:
//   1  : key parsed (span in last_str_*; ':' consumed)
//   0  : '}' reached and consumed (end of object)
//   -1 : syntax/EOF/string error (r.pos[2] set)
pub fn jr_next_key(src: u8_buf, mut r: JsonReader, first: int) -> int {
    let end = r.pos[1]
    mut p = json_skip_ws(src, r.pos[0], end)
    if p >= end { r.pos[0] = p; r.pos[2] = 1; return -1 }

    let c = src[p]
    if first != 0 {
        if c == 125 {
            r.pos[0] = p + 1
            return 0
        }
    } else {
        if c == 125 {
            r.pos[0] = p + 1
            return 0
        }
        if c != 44 {
            r.pos[0] = p
            r.pos[2] = 2
            return -1
        }
        p = json_skip_ws(src, p + 1, end)
        if p >= end { r.pos[0] = p; r.pos[2] = 1; return -1 }
    }

    if src[p] != 34 {
        r.pos[0] = p
        r.pos[2] = 2
        return -1
    }
    r.pos[0] = p
    if jr_str(src, r) == 0 { return -1 }
    p = json_skip_ws(src, r.pos[0], end)
    if p >= end || src[p] != 58 {
        r.pos[0] = p
        r.pos[2] = 2
        return -1
    }
    r.pos[0] = p + 1
    return 1
}

pub fn jr_key_eq(src: u8_buf, r: JsonReader, key: str) -> int {
    if r.pos[5] != 0 { return u8_eq(r.scratch, r.pos[3], r.pos[4], key) }
    return u8_eq(src, r.pos[3], r.pos[4], key)
}

pub fn jr_begin_arr(src: u8_buf, mut r: JsonReader) -> int {
    let p = json_skip_ws(src, r.pos[0], r.pos[1])
    if p >= r.pos[1] || src[p] != 91 {
        r.pos[0] = p
        r.pos[2] = 2
        return 0
    }
    r.pos[0] = p + 1
    return 1
}

// Checks for next array element.
// Returns:
//   1  : positioned at start of next element value
//   0  : ']' reached and consumed
//   -1 : syntax/EOF error
pub fn jr_next_elem(src: u8_buf, mut r: JsonReader, first: int) -> int {
    let end = r.pos[1]
    mut p = json_skip_ws(src, r.pos[0], end)
    if p >= end { r.pos[0] = p; r.pos[2] = 1; return -1 }

    if first != 0 {
        if src[p] == 93 {
            r.pos[0] = p + 1
            return 0
        }
        r.pos[0] = p
        return 1
    }
    if src[p] == 93 {
        r.pos[0] = p + 1
        return 0
    }
    if src[p] != 44 {
        r.pos[0] = p
        r.pos[2] = 2
        return -1
    }
    p = json_skip_ws(src, p + 1, end)
    if p >= end { r.pos[0] = p; r.pos[2] = 1; return -1 }
    if src[p] == 93 {
        r.pos[0] = p
        r.pos[2] = 2
        return -1
    }
    r.pos[0] = p
    return 1
}

pub fn jr_null(src: u8_buf, mut r: JsonReader) -> int {
    let end = r.pos[1]
    let p = json_skip_ws(src, r.pos[0], end)
    if p + 4 > end || u8_le(src, p, 4) != 1819047278 {
        r.pos[0] = p
        r.pos[2] = 9
        return 0
    }
    r.pos[0] = p + 4
    return 1
}

pub fn jr_bool(src: u8_buf, mut r: JsonReader) -> int {
    let end = r.pos[1]
    let p = json_skip_ws(src, r.pos[0], end)
    if p + 4 <= end && u8_le(src, p, 4) == 1702195828 {
        r.pos[0] = p + 4
        return 1
    }
    if p + 5 <= end && u8_le(src, p, 4) == 1936482662 && src[p + 4] == 101 {
        r.pos[0] = p + 5
        return 0
    }
    r.pos[0] = p
    r.pos[2] = 9
    return 0
}

pub fn jr_i64(src: u8_buf, mut r: JsonReader) -> int {
    let end = r.pos[1]
    let p = json_skip_ws(src, r.pos[0], end)
    let err = json_parse_num(src, p, end, r.tmp, r.fval)
    if err != 0 {
        r.pos[0] = r.tmp[0]
        r.pos[2] = err
        return 0
    }
    if r.tmp[1] != 4 {
        r.pos[0] = p
        r.pos[2] = 9
        return 0
    }
    r.pos[0] = r.tmp[0]
    r.pos[6] = r.tmp[2]
    return r.tmp[2]
}

pub fn jr_f64(src: u8_buf, mut r: JsonReader) -> float {
    let end = r.pos[1]
    let p = json_skip_ws(src, r.pos[0], end)
    let err = json_parse_num(src, p, end, r.tmp, r.fval)
    if err != 0 {
        r.pos[0] = r.tmp[0]
        r.pos[2] = err
        return 0.0
    }
    r.pos[0] = r.tmp[0]
    return r.fval[0]
}

pub fn jr_str(src: u8_buf, mut r: JsonReader) -> int {
    let end = r.pos[1]
    let p = json_skip_ws(src, r.pos[0], end)
    if p >= end || src[p] != 34 {
        r.pos[0] = p
        r.pos[2] = 4
        return 0
    }
    let q = json_scan_str_fast(src, p + 1, end)
    if q >= 0 {
        r.pos[0] = q + 1
        r.pos[3] = p + 1
        r.pos[4] = q - (p + 1)
        r.pos[5] = 0
        return 1
    }
    if q == -1 {
        r.pos[0] = p
        r.pos[2] = 4
        return 0
    }
    let err = json_unescape_into(src, p + 1, end, r.scratch, 0, r.scratch_cap, r.tmp)
    if err != 0 {
        r.pos[0] = r.tmp[0]
        r.pos[2] = err
        return 0
    }
    r.pos[0] = r.tmp[0]
    r.pos[3] = 0
    r.pos[4] = r.tmp[1]
    r.pos[5] = 1
    return 1
}

pub fn jr_str_eq(src: u8_buf, r: JsonReader, target: str) -> int {
    return jr_key_eq(src, r, target)
}

pub fn jr_str_copy(src: u8_buf, r: JsonReader, mut dst: u8_buf, dst_off: int) -> int {
    if r.pos[5] != 0 { return buf_copy(dst, dst_off, r.scratch, r.pos[3], r.pos[4]) }
    return buf_copy(dst, dst_off, src, r.pos[3], r.pos[4])
}

// Skips any valid JSON value iteratively (respecting RFC 8259 strings, numbers, and max_depth).
pub fn jr_skip_value(src: u8_buf, mut r: JsonReader) -> int {
    let end = r.pos[1]
    mut p = json_skip_ws(src, r.pos[0], end)
    if p >= end { r.pos[0] = p; r.pos[2] = 1; return 0 }

    let c0 = src[p]
    if c0 != 123 && c0 != 91 {
        if c0 == 34 {
            let q = json_scan_str_fast(src, p + 1, end)
            if q >= 0 {
                r.pos[0] = q + 1
                return 1
            }
            if q == -1 { r.pos[0] = p; r.pos[2] = 4; return 0 }
            let err = json_validate_escaped_str(src, p + 1, end, r.tmp)
            r.pos[0] = r.tmp[0]
            if err != 0 { r.pos[2] = err; return 0 }
            return 1
        }
        if c0 == 116 {
            if p + 4 > end || u8_le(src, p, 4) != 1702195828 { r.pos[0] = p; r.pos[2] = 2; return 0 }
            r.pos[0] = p + 4
            return 1
        }
        if c0 == 102 {
            if p + 5 > end || u8_le(src, p, 4) != 1936482662 || src[p + 4] != 101 { r.pos[0] = p; r.pos[2] = 2; return 0 }
            r.pos[0] = p + 5
            return 1
        }
        if c0 == 110 {
            if p + 4 > end || u8_le(src, p, 4) != 1819047278 { r.pos[0] = p; r.pos[2] = 2; return 0 }
            r.pos[0] = p + 4
            return 1
        }
        if c0 == 45 || (c0 >= 48 && c0 <= 57) {
            let err = json_parse_num(src, p, end, r.tmp, r.fval)
            r.pos[0] = r.tmp[0]
            if err != 0 { r.pos[2] = err; return 0 }
            return 1
        }
        r.pos[0] = p
        r.pos[2] = 2
        return 0
    }

    // Container skip via explicit iterative stack validating nested JSON (zero allocations)
    mut depth = 1
    if c0 == 123 { r.modes[0] = 1 } else { r.modes[0] = 2 }
    p += 1
    mut state = 1
    if c0 == 91 {
        p = json_skip_ws(src, p, end)
        if p < end && src[p] == 93 {
            r.pos[0] = p + 1
            return 1
        }
        state = 0
    }

    while depth > 0 {
        if state == 1 || state == 3 {
            p = json_skip_ws(src, p, end)
            if p >= end { r.pos[0] = p; r.pos[2] = 1; return 0 }
            if state == 1 && src[p] == 125 {
                p += 1
                depth -= 1
                if depth == 0 { r.pos[0] = p; return 1 }
                state = 2
            } else {
                if src[p] != 34 { r.pos[0] = p; r.pos[2] = 2; return 0 }
                let q = json_scan_str_fast(src, p + 1, end)
                if q >= 0 {
                    p = q + 1
                } else if q == -1 {
                    r.pos[0] = p; r.pos[2] = 4; return 0
                } else {
                    let err = json_validate_escaped_str(src, p + 1, end, r.tmp)
                    if err != 0 { r.pos[0] = r.tmp[0]; r.pos[2] = err; return 0 }
                    p = r.tmp[0]
                }
                p = json_skip_ws(src, p, end)
                if p >= end || src[p] != 58 { r.pos[0] = p; r.pos[2] = 2; return 0 }
                p += 1
                state = 0
            }
        } else if state == 2 {
            p = json_skip_ws(src, p, end)
            if p >= end { r.pos[0] = p; r.pos[2] = 1; return 0 }
            let ch = src[p]
            let mode = r.modes[depth - 1]
            if ch == 44 {
                p += 1
                if mode == 1 {
                    state = 3
                } else {
                    p = json_skip_ws(src, p, end)
                    if p < end && src[p] == 93 { r.pos[0] = p; r.pos[2] = 2; return 0 }
                    state = 0
                }
            } else if (mode == 1 && ch == 125) || (mode == 2 && ch == 93) {
                p += 1
                depth -= 1
                if depth == 0 { r.pos[0] = p; return 1 }
                state = 2
            } else {
                r.pos[0] = p; r.pos[2] = 2; return 0
            }
        } else {
            // state == 0: value
            p = json_skip_ws(src, p, end)
            if p >= end { r.pos[0] = p; r.pos[2] = 1; return 0 }
            let ch = src[p]
            if ch == 123 {
                if depth >= r.max_depth { r.pos[0] = p; r.pos[2] = 6; return 0 }
                r.modes[depth] = 1
                depth += 1
                p += 1
                state = 1
            } else if ch == 91 {
                if depth >= r.max_depth { r.pos[0] = p; r.pos[2] = 6; return 0 }
                r.modes[depth] = 2
                depth += 1
                p = json_skip_ws(src, p + 1, end)
                if p < end && src[p] == 93 {
                    p += 1
                    depth -= 1
                    if depth == 0 { r.pos[0] = p; return 1 }
                    state = 2
                } else {
                    state = 0
                }
            } else {
                if ch == 34 {
                    let q = json_scan_str_fast(src, p + 1, end)
                    if q >= 0 {
                        p = q + 1
                    } else if q == -1 {
                        r.pos[0] = p; r.pos[2] = 4; return 0
                    } else {
                        let err = json_validate_escaped_str(src, p + 1, end, r.tmp)
                        if err != 0 { r.pos[0] = r.tmp[0]; r.pos[2] = err; return 0 }
                        p = r.tmp[0]
                    }
                } else if ch == 116 {
                    if p + 4 > end || u8_le(src, p, 4) != 1702195828 { r.pos[0] = p; r.pos[2] = 2; return 0 }
                    p += 4
                } else if ch == 102 {
                    if p + 5 > end || u8_le(src, p, 4) != 1936482662 || src[p + 4] != 101 { r.pos[0] = p; r.pos[2] = 2; return 0 }
                    p += 5
                } else if ch == 110 {
                    if p + 4 > end || u8_le(src, p, 4) != 1819047278 { r.pos[0] = p; r.pos[2] = 2; return 0 }
                    p += 4
                } else if ch == 45 || (ch >= 48 && ch <= 57) {
                    let err = json_parse_num(src, p, end, r.tmp, r.fval)
                    if err != 0 { r.pos[0] = r.tmp[0]; r.pos[2] = err; return 0 }
                    p = r.tmp[0]
                } else {
                    r.pos[0] = p; r.pos[2] = 2; return 0
                }
                state = 2
            }
        }
    }
    r.pos[0] = p
    return 1
}

pub fn jr_finish(src: u8_buf, mut r: JsonReader) -> int {
    let p = json_skip_ws(src, r.pos[0], r.pos[1])
    r.pos[0] = p
    if p != r.pos[1] {
        r.pos[2] = 7
        return 0
    }
    return 1
}

