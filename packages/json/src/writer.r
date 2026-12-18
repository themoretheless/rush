// ---------------------------------------------------------------------------
// 3. Zero-Allocation Fast Serializer (JsonWriter)
// ---------------------------------------------------------------------------

struct JsonWriter {
    buf: u8_buf,
    // meta[0]=len, meta[1]=depth, meta[2]=err, meta[3]=expect_val (right after jw_key)
    meta: i64_buf,
    flags: u8_buf,
    tape_modes: u8_buf,
    tape_ekeys: u8_buf,
    scratch: u8_buf,
    scratch_cap: int,
    cap: int,
    max_depth: int
}

pub fn jw_new(cap: int, max_depth: int) -> JsonWriter {
    return JsonWriter {
        buf: u8_buf(cap),
        meta: i64_buf(8),
        flags: u8_buf(max_depth),
        tape_modes: u8_buf(max_depth),
        tape_ekeys: u8_buf(max_depth),
        scratch: u8_buf(1024),
        scratch_cap: 1024,
        cap: cap,
        max_depth: max_depth
    }
}

pub fn jw_reset(mut w: JsonWriter) -> int {
    w.meta[0] = 0
    w.meta[1] = 0
    w.meta[2] = 0
    w.meta[3] = 0
    return 0
}

pub fn jw_len(w: JsonWriter) -> int { return w.meta[0] }
pub fn jw_err(w: JsonWriter) -> int { return w.meta[2] }

fn jw_before_val(mut w: JsonWriter) -> int {
    if w.meta[2] != 0 { return 0 }
    if w.meta[3] != 0 {
        w.meta[3] = 0
        return 1
    }
    let d = w.meta[1]
    if d > 0 {
        if w.flags[d - 1] != 0 {
            let p = w.meta[0]
            if p >= w.cap { w.meta[2] = 8; return 0 }
            w.buf[p] = 44
            w.meta[0] = p + 1
        } else {
            w.flags[d - 1] = 1
        }
    }
    return 1
}

pub fn jw_begin_obj(mut w: JsonWriter) -> int {
    if jw_before_val(w) == 0 { return w.meta[2] }
    let d = w.meta[1]
    if d >= w.max_depth { w.meta[2] = 6; return 6 }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 123
    w.meta[0] = p + 1
    w.flags[d] = 0
    w.meta[1] = d + 1
    return 0
}

pub fn jw_end_obj(mut w: JsonWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d <= 0 { w.meta[2] = 2; return 2 }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 125
    w.meta[0] = p + 1
    w.meta[1] = d - 1
    return 0
}

pub fn jw_begin_arr(mut w: JsonWriter) -> int {
    if jw_before_val(w) == 0 { return w.meta[2] }
    let d = w.meta[1]
    if d >= w.max_depth { w.meta[2] = 6; return 6 }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 91
    w.meta[0] = p + 1
    w.flags[d] = 0
    w.meta[1] = d + 1
    return 0
}

pub fn jw_end_arr(mut w: JsonWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d <= 0 { w.meta[2] = 2; return 2 }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 93
    w.meta[0] = p + 1
    w.meta[1] = d - 1
    return 0
}

pub fn jw_null(mut w: JsonWriter) -> int {
    if jw_before_val(w) == 0 { return w.meta[2] }
    let p = w.meta[0]
    if p + 4 > w.cap { w.meta[2] = 8; return 8 }
    u8_put_le(w.buf, p, 4, 1819047278)
    w.meta[0] = p + 4
    return 0
}

pub fn jw_bool(mut w: JsonWriter, v: int) -> int {
    if jw_before_val(w) == 0 { return w.meta[2] }
    let p = w.meta[0]
    if v != 0 {
        if p + 4 > w.cap { w.meta[2] = 8; return 8 }
        u8_put_le(w.buf, p, 4, 1702195828)
        w.meta[0] = p + 4
    } else {
        if p + 5 > w.cap { w.meta[2] = 8; return 8 }
        u8_put_le(w.buf, p, 4, 1936482662)
        w.buf[p + 4] = 101
        w.meta[0] = p + 5
    }
    return 0
}

pub fn jw_i64(mut w: JsonWriter, v: int) -> int {
    if jw_before_val(w) == 0 { return w.meta[2] }
    let p = w.meta[0]
    if p + 24 > w.cap { w.meta[2] = 8; return 8 }
    let nw = u8_write_int(w.buf, p, v)
    if nw <= 0 { w.meta[2] = 8; return 8 }
    w.meta[0] = p + nw
    return 0
}

fn json_is_finite_pos(x: float) -> int {
    // Reject NaN (x != x) and +Inf (x == x * 0.5 && x > 0.0)
    if x != x { return 0 }
    if x > 0.0 && x * 0.5 == x { return 0 }
    return 1
}

// Shared zero-alloc f64 decimal/scientific formatter into buf[p0..cap].
// Returns new cursor >= 0 on success or -8 on capacity overflow.
fn json_write_f64_into(mut buf: u8_buf, p0: int, cap: int, v0: float) -> int {
    mut v = v0
    mut p = p0
    if v == 0.0 {
        if p + 3 > cap { return -8 }
        buf[p] = 48
        buf[p + 1] = 46
        buf[p + 2] = 48
        return p + 3
    }
    if v < 0.0 {
        if p + 1 > cap { return -8 }
        buf[p] = 45
        p += 1
        v = 0.0 - v
    }
    if json_is_finite_pos(v) == 0 {
        if p + 4 > cap { return -8 }
        u8_put_le(buf, p, 4, 1819047278)
        return p + 4
    }

    if v >= 0.000001 && v < 1000000000000000.0 {
        let int_part = int(v)
        mut rem = v - float(int_part)
        let scale = 1000000000
        mut frac = int(rem * 1000000000.0 + 0.5)
        mut ip = int_part
        if frac >= scale {
            frac -= scale
            ip += 1
        }
        if p + 32 > cap { return -8 }
        let ni = u8_write_int(buf, p, ip)
        p += ni
        if frac == 0 { return p }
        buf[p] = 46
        p += 1
        mut digits = 9
        while frac > 0 && (frac % 10) == 0 {
            frac /= 10
            digits -= 1
        }
        mut i = digits - 1
        while i >= 0 {
            buf[p + i] = 48 + (frac % 10)
            frac /= 10
            i -= 1
        }
        return p + digits
    }

    mut exp = 0
    if v >= 10.0 {
        while v >= 100000000.0 { v /= 100000000.0; exp += 8 }
        while v >= 10.0 { v /= 10.0; exp += 1 }
    } else {
        while v < 0.00000001 { v *= 100000000.0; exp -= 8 }
        while v < 1.0 { v *= 10.0; exp -= 1 }
    }
    mut scaled = int(v * 100000000.0 + 0.5)
    if scaled >= 1000000000 {
        scaled /= 10
        exp += 1
    }
    if p + 32 > cap { return -8 }
    let lead = scaled / 100000000
    mut tail = scaled % 100000000
    buf[p] = 48 + lead
    p += 1
    if tail != 0 {
        buf[p] = 46
        p += 1
        mut digs = 8
        while tail > 0 && (tail % 10) == 0 {
            tail /= 10
            digs -= 1
        }
        mut j = digs - 1
        while j >= 0 {
            buf[p + j] = 48 + (tail % 10)
            tail /= 10
            j -= 1
        }
        p += digs
    }
    buf[p] = 101
    p += 1
    let ne = u8_write_int(buf, p, exp)
    return p + ne
}

fn jw_write_f64_digits(mut w: JsonWriter, v0: float) -> int {
    let np = json_write_f64_into(w.buf, w.meta[0], w.cap, v0)
    if np < 0 {
        w.meta[2] = 8
        return 8
    }
    w.meta[0] = np
    return 0
}

pub fn jw_f64(mut w: JsonWriter, v: float) -> int {
    if jw_before_val(w) == 0 { return w.meta[2] }
    return jw_write_f64_digits(w, v)
}

fn json_hex_char(nibble: int) -> int {
    if nibble < 10 { return 48 + nibble }
    return 87 + nibble
}

// Writes escaped bytes of src[off .. off+n] into w.buf using 8-byte SWAR scan + bulk buf_copy.
fn jw_write_escaped_span(mut w: JsonWriter, src: u8_buf, off: int, n: int) -> int {
    let m01 = 72340172838076673
    let m20 = m01 * 32
    let m80 = m01 << 7
    let m22 = m01 * 34
    let m5c = m01 * 92

    mut p = w.meta[0]
    let cap = w.cap
    if p + 2 + n > cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 34
    p += 1

    mut s = off
    let end = off + n
    mut clean_start = off

    // Scan 8 bytes at a time for any byte < 0x20, '"' (34), or '\\' (92)
    while s + 8 <= end {
        let wd = u8_le(src, s, 8)
        let ctrl = (wd - m20) & (wd ^ -1) & m80
        let xq = wd ^ m22
        let has_q = (xq - m01) & (xq ^ -1) & m80
        let xb = wd ^ m5c
        let has_b = (xb - m01) & (xb ^ -1) & m80
        if ctrl == 0 && has_q == 0 && has_b == 0 {
            s += 8
        } else {
            // Drain bytes inside this 8-byte word
            let word_end = s + 8
            while s < word_end {
                let c = src[s]
                if c < 32 || c == 34 || c == 92 {
                    let run = s - clean_start
                    if run > 0 {
                        if p + run > cap { w.meta[2] = 8; return 8 }
                        buf_copy(w.buf, p, src, clean_start, run)
                        p += run
                    }
                    if c == 34 || c == 92 {
                        if p + 2 > cap { w.meta[2] = 8; return 8 }
                        w.buf[p] = 92
                        w.buf[p + 1] = c
                        p += 2
                    } else if c == 10 {
                        if p + 2 > cap { w.meta[2] = 8; return 8 }
                        w.buf[p] = 92; w.buf[p + 1] = 110; p += 2
                    } else if c == 13 {
                        if p + 2 > cap { w.meta[2] = 8; return 8 }
                        w.buf[p] = 92; w.buf[p + 1] = 114; p += 2
                    } else if c == 9 {
                        if p + 2 > cap { w.meta[2] = 8; return 8 }
                        w.buf[p] = 92; w.buf[p + 1] = 116; p += 2
                    } else if c == 8 {
                        if p + 2 > cap { w.meta[2] = 8; return 8 }
                        w.buf[p] = 92; w.buf[p + 1] = 98; p += 2
                    } else if c == 12 {
                        if p + 2 > cap { w.meta[2] = 8; return 8 }
                        w.buf[p] = 92; w.buf[p + 1] = 102; p += 2
                    } else {
                        if p + 6 > cap { w.meta[2] = 8; return 8 }
                        w.buf[p] = 92; w.buf[p + 1] = 117; w.buf[p + 2] = 48; w.buf[p + 3] = 48
                        w.buf[p + 4] = json_hex_char(c >> 4)
                        w.buf[p + 5] = json_hex_char(c & 15)
                        p += 6
                    }
                    clean_start = s + 1
                }
                s += 1
            }
        }
    }

    while s < end {
        let c = src[s]
        if c < 32 || c == 34 || c == 92 {
            let run = s - clean_start
            if run > 0 {
                if p + run > cap { w.meta[2] = 8; return 8 }
                buf_copy(w.buf, p, src, clean_start, run)
                p += run
            }
            if c == 34 || c == 92 {
                if p + 2 > cap { w.meta[2] = 8; return 8 }
                w.buf[p] = 92; w.buf[p + 1] = c; p += 2
            } else if c == 10 {
                if p + 2 > cap { w.meta[2] = 8; return 8 }
                w.buf[p] = 92; w.buf[p + 1] = 110; p += 2
            } else if c == 13 {
                if p + 2 > cap { w.meta[2] = 8; return 8 }
                w.buf[p] = 92; w.buf[p + 1] = 114; p += 2
            } else if c == 9 {
                if p + 2 > cap { w.meta[2] = 8; return 8 }
                w.buf[p] = 92; w.buf[p + 1] = 116; p += 2
            } else if c == 8 {
                if p + 2 > cap { w.meta[2] = 8; return 8 }
                w.buf[p] = 92; w.buf[p + 1] = 98; p += 2
            } else if c == 12 {
                if p + 2 > cap { w.meta[2] = 8; return 8 }
                w.buf[p] = 92; w.buf[p + 1] = 102; p += 2
            } else {
                if p + 6 > cap { w.meta[2] = 8; return 8 }
                w.buf[p] = 92; w.buf[p + 1] = 117; w.buf[p + 2] = 48; w.buf[p + 3] = 48
                w.buf[p + 4] = json_hex_char(c >> 4)
                w.buf[p + 5] = json_hex_char(c & 15)
                p += 6
            }
            clean_start = s + 1
        }
        s += 1
    }

    let tail = end - clean_start
    if tail > 0 {
        if p + tail > cap { w.meta[2] = 8; return 8 }
        buf_copy(w.buf, p, src, clean_start, tail)
        p += tail
    }
    if p >= cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 34
    w.meta[0] = p + 1
    return 0
}

pub fn jw_str_bytes(mut w: JsonWriter, src: u8_buf, off: int, n: int) -> int {
    if jw_before_val(w) == 0 { return w.meta[2] }
    return jw_write_escaped_span(w, src, off, n)
}

// Fast string literal serializer: inspects whether escaping is needed in-place with zero extra allocs.
pub fn jw_str(mut w: JsonWriter, s: str) -> int {
    if jw_before_val(w) == 0 { return w.meta[2] }
    let slen = len(s)
    let p = w.meta[0]
    if p + 2 + slen > w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 34
    let nw = u8_write_str(w.buf, p + 1, s)
    // Check SWAR on w.buf[p+1 .. p+1+nw]
    let m01 = 72340172838076673
    let m20 = m01 * 32
    let m80 = m01 << 7
    let m22 = m01 * 34
    let m5c = m01 * 92
    mut i = p + 1
    let end = p + 1 + nw
    mut needs_esc = 0
    while i + 8 <= end {
        let wd = u8_le(w.buf, i, 8)
        let ctrl = (wd - m20) & (wd ^ -1) & m80
        let xq = wd ^ m22
        let has_q = (xq - m01) & (xq ^ -1) & m80
        let xb = wd ^ m5c
        let has_b = (xb - m01) & (xb ^ -1) & m80
        if ctrl != 0 || has_q != 0 || has_b != 0 {
            needs_esc = 1
            break
        }
        i += 8
    }
    if needs_esc == 0 {
        while i < end {
            let c = w.buf[i]
            if c < 32 || c == 34 || c == 92 { needs_esc = 1; break }
            i += 1
        }
    }
    if needs_esc == 0 {
        w.buf[end] = 34
        w.meta[0] = end + 1
        return 0
    }
    // Slow path for escaped literal strings: copy to non-overlapping scratch before escaping.
    if nw <= w.scratch_cap {
        buf_copy(w.scratch, 0, w.buf, p + 1, nw)
        return jw_write_escaped_span(w, w.scratch, 0, nw)
    }
    mut tmp = u8_buf(nw)
    buf_copy(tmp, 0, w.buf, p + 1, nw)
    return jw_write_escaped_span(w, tmp, 0, nw)
}

// Writes an ASCII/UTF-8 object key + ':' directly with comma handling.
pub fn jw_key(mut w: JsonWriter, key: str) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d <= 0 { w.meta[2] = 2; return 2 }
    if w.flags[d - 1] != 0 {
        let p0 = w.meta[0]
        if p0 >= w.cap { w.meta[2] = 8; return 8 }
        w.buf[p0] = 44
        w.meta[0] = p0 + 1
    } else {
        w.flags[d - 1] = 1
    }
    // Temporarily write key string as value, then append ':' and mark expect_val = 1
    w.meta[3] = 1
    let err = jw_str(w, key)
    if err != 0 { return err }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 58
    w.meta[0] = p + 1
    w.meta[3] = 1
    return 0
}

// Ultra-fast key writer for known safe ASCII keys (no quotes/backslashes/control chars).
pub fn jw_key_raw(mut w: JsonWriter, key: str) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    mut p = w.meta[0]
    let klen = len(key)
    if p + klen + 4 > w.cap { w.meta[2] = 8; return 8 }
    if d > 0 {
        if w.flags[d - 1] != 0 {
            w.buf[p] = 44
            p += 1
        } else {
            w.flags[d - 1] = 1
        }
    }
    w.buf[p] = 34
    let nw = u8_write_str(w.buf, p + 1, key)
    p += 1 + nw
    w.buf[p] = 34
    w.buf[p + 1] = 58
    w.meta[0] = p + 2
    w.meta[3] = 1
    return 0
}

pub fn jw_key_bytes(mut w: JsonWriter, src: u8_buf, off: int, n: int) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d > 0 {
        if w.flags[d - 1] != 0 {
            let p0 = w.meta[0]
            if p0 >= w.cap { w.meta[2] = 8; return 8 }
            w.buf[p0] = 44
            w.meta[0] = p0 + 1
        } else {
            w.flags[d - 1] = 1
        }
    }
    w.meta[3] = 1
    let err = jw_str_bytes(w, src, off, n)
    if err != 0 { return err }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 58
    w.meta[0] = p + 1
    w.meta[3] = 1
    return 0
}

pub fn jw_raw_bytes(mut w: JsonWriter, src: u8_buf, off: int, n: int) -> int {
    if jw_before_val(w) == 0 { return w.meta[2] }
    let p = w.meta[0]
    if p + n > w.cap { w.meta[2] = 8; return 8 }
    buf_copy(w.buf, p, src, off, n)
    w.meta[0] = p + n
    return 0
}

pub fn jw_newline(mut w: JsonWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 10
    w.meta[0] = p + 1
    return 0
}

// Serializes any subtree of a JsonTape iteratively (zero allocations).
pub fn jw_write_tape(mut w: JsonWriter, src: u8_buf, t: JsonTape, root_idx: int) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let rk = t.kinds[root_idx]
    mut stop = root_idx + 1
    if rk == 8 || rk == 10 {
        stop = t.a[root_idx] + 1
    }
    mut sdepth = 0

    mut i = root_idx
    while i < stop {
        let k = t.kinds[i]
        if k == 9 {
            let err = jw_end_obj(w)
            if err != 0 { return err }
            sdepth -= 1
            if sdepth > 0 && w.tape_modes[sdepth - 1] == 1 {
                w.tape_ekeys[sdepth - 1] = 1
            }
        } else if k == 11 {
            let err = jw_end_arr(w)
            if err != 0 { return err }
            sdepth -= 1
            if sdepth > 0 && w.tape_modes[sdepth - 1] == 1 {
                w.tape_ekeys[sdepth - 1] = 1
            }
        } else if sdepth > 0 && w.tape_modes[sdepth - 1] == 1 && w.tape_ekeys[sdepth - 1] != 0 {
            if k == 6 {
                let err = jw_key_bytes(w, src, t.a[i], t.b[i])
                if err != 0 { return err }
            } else {
                let err = jw_key_bytes(w, t.scratch, t.a[i], t.b[i])
                if err != 0 { return err }
            }
            w.tape_ekeys[sdepth - 1] = 0
        } else if k == 8 {
            let err = jw_begin_obj(w)
            if err != 0 { return err }
            w.tape_modes[sdepth] = 1
            w.tape_ekeys[sdepth] = 1
            sdepth += 1
        } else if k == 10 {
            let err = jw_begin_arr(w)
            if err != 0 { return err }
            w.tape_modes[sdepth] = 2
            w.tape_ekeys[sdepth] = 0
            sdepth += 1
        } else if k == 1 {
            let err = jw_null(w)
            if err != 0 { return err }
            if sdepth > 0 && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 2 {
            let err = jw_bool(w, 0)
            if err != 0 { return err }
            if sdepth > 0 && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 3 {
            let err = jw_bool(w, 1)
            if err != 0 { return err }
            if sdepth > 0 && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 4 {
            let err = jw_i64(w, t.a[i])
            if err != 0 { return err }
            if sdepth > 0 && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 5 {
            let err = jw_f64(w, t.floats[t.a[i]])
            if err != 0 { return err }
            if sdepth > 0 && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 6 {
            let err = jw_str_bytes(w, src, t.a[i], t.b[i])
            if err != 0 { return err }
            if sdepth > 0 && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 7 {
            let err = jw_str_bytes(w, t.scratch, t.a[i], t.b[i])
            if err != 0 { return err }
            if sdepth > 0 && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        }
        i += 1
    }
    return w.meta[2]
}

