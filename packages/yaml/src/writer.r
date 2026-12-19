// ---------------------------------------------------------------------------
// 3. Zero-Allocation Fast Block & Flow Serializer (YamlWriter)
// ---------------------------------------------------------------------------

struct YamlWriter {
    buf: u8_buf,
    // meta[0]=len, meta[1]=depth, meta[2]=err, meta[3]=after_key, meta[4]=after_dash
    meta: i64_buf,
    modes: u8_buf,
    indents: i64_buf,
    counts: i64_buf,
    tape_modes: u8_buf,
    tape_ekeys: u8_buf,
    scratch: u8_buf,
    scratch_cap: int,
    cap: int,
    max_depth: int
}

pub fn yw_new(cap: int, max_depth: int) -> YamlWriter {
    return YamlWriter {
        buf: u8_buf(cap),
        meta: i64_buf(8),
        modes: u8_buf(max_depth),
        indents: i64_buf(max_depth),
        counts: i64_buf(max_depth),
        tape_modes: u8_buf(max_depth),
        tape_ekeys: u8_buf(max_depth),
        scratch: u8_buf(1024),
        scratch_cap: 1024,
        cap: cap,
        max_depth: max_depth
    }
}

pub fn yw_reset(mut w: YamlWriter) -> int {
    w.meta[0] = 0
    w.meta[1] = 0
    w.meta[2] = 0
    w.meta[3] = 0
    w.meta[4] = 0
    return 0
}

pub fn yw_len(w: YamlWriter) -> int { return w.meta[0] }
pub fn yw_err(w: YamlWriter) -> int { return w.meta[2] }

pub fn yw_doc_start(mut w: YamlWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let p = w.meta[0]
    if p + 4 > w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 45; w.buf[p + 1] = 45; w.buf[p + 2] = 45; w.buf[p + 3] = 10
    w.meta[0] = p + 4
    w.meta[1] = 0
    w.meta[3] = 0
    w.meta[4] = 0
    return 0
}

pub fn yw_doc_end(mut w: YamlWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let p = w.meta[0]
    if p + 4 > w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 46; w.buf[p + 1] = 46; w.buf[p + 2] = 46; w.buf[p + 3] = 10
    w.meta[0] = p + 4
    return 0
}

fn yw_write_indent(mut w: YamlWriter, n: int) -> int {
    if n <= 0 { return 0 }
    let p = w.meta[0]
    if p + n > w.cap { w.meta[2] = 8; return 8 }
    mut i = 0
    while i + 8 <= n {
        u8_put_le(w.buf, p + i, 8, 2314885530818453536)
        i += 8
    }
    while i < n { w.buf[p + i] = 32; i += 1 }
    w.meta[0] = p + n
    return 0
}

// Prepares prefix before writing a value (scalar or nested container).
fn yw_before_val(mut w: YamlWriter) -> int {
    if w.meta[2] != 0 { return 0 }
    let d = w.meta[1]
    if w.meta[3] != 0 {
        w.meta[3] = 0
        let p = w.meta[0]
        if p >= w.cap { w.meta[2] = 8; return 0 }
        w.buf[p] = 32
        w.meta[0] = p + 1
        return 1
    }
    if d <= 0 { return 1 }
    let mode = w.modes[d - 1]
    if mode == 2 {
        // Block sequence item: indent + "- "
        w.counts[d - 1] = w.counts[d - 1] + 1
        if yw_write_indent(w, w.indents[d - 1]) != 0 { return 0 }
        let p = w.meta[0]
        if p + 2 > w.cap { w.meta[2] = 8; return 0 }
        w.buf[p] = 45; w.buf[p + 1] = 32
        w.meta[0] = p + 2
        w.meta[4] = 1
        return 1
    }
    if mode == 4 {
        // Flow sequence item: ", " if not first
        if w.counts[d - 1] > 0 {
            let p = w.meta[0]
            if p + 2 > w.cap { w.meta[2] = 8; return 0 }
            w.buf[p] = 44; w.buf[p + 1] = 32
            w.meta[0] = p + 2
        }
        w.counts[d - 1] = w.counts[d - 1] + 1
        return 1
    }
    return 1
}

// Terminates line if inside block context, clears after_dash.
fn yw_after_scalar(mut w: YamlWriter) -> int {
    w.meta[4] = 0
    let d = w.meta[1]
    if d == 0 || w.modes[d - 1] <= 2 {
        let p = w.meta[0]
        if p >= w.cap { w.meta[2] = 8; return 8 }
        w.buf[p] = 10
        w.meta[0] = p + 1
    }
    return 0
}

pub fn yw_begin_map(mut w: YamlWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d >= w.max_depth { w.meta[2] = 6; return 6 }
    if d > 0 && w.modes[d - 1] >= 3 {
        return yw_begin_flow_map(w)
    }
    mut ind = 0
    if w.meta[3] != 0 {
        w.meta[3] = 0
        let p = w.meta[0]
        if p >= w.cap { w.meta[2] = 8; return 8 }
        w.buf[p] = 10
        w.meta[0] = p + 1
        ind = w.indents[d - 1] + 2
    } else if d > 0 && w.modes[d - 1] == 2 {
        // Nested map directly as sequence item: compact `- ` on first key
        w.counts[d - 1] = w.counts[d - 1] + 1
        if yw_write_indent(w, w.indents[d - 1]) != 0 { return w.meta[2] }
        let p = w.meta[0]
        if p + 2 > w.cap { w.meta[2] = 8; return 8 }
        w.buf[p] = 45; w.buf[p + 1] = 32
        w.meta[0] = p + 2
        w.meta[4] = 1
        ind = w.indents[d - 1] + 2
    }
    w.modes[d] = 1
    w.indents[d] = ind
    w.counts[d] = 0
    w.meta[1] = d + 1
    return 0
}

pub fn yw_end_map(mut w: YamlWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d <= 0 { w.meta[2] = 2; return 2 }
    if w.modes[d - 1] == 3 { return yw_end_flow_map(w) }
    if w.counts[d - 1] == 0 {
        // Empty block map -> emit explicit `{}\n` at value position
        if w.meta[4] != 0 {
            w.meta[4] = 0
        } else if d > 1 {
            if yw_write_indent(w, w.indents[d - 1]) != 0 { return w.meta[2] }
        }
        let p = w.meta[0]
        if p + 3 > w.cap { w.meta[2] = 8; return 8 }
        w.buf[p] = 123; w.buf[p + 1] = 125; w.buf[p + 2] = 10
        w.meta[0] = p + 3
    }
    w.meta[1] = d - 1
    return 0
}

pub fn yw_begin_seq(mut w: YamlWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d >= w.max_depth { w.meta[2] = 6; return 6 }
    if d > 0 && w.modes[d - 1] >= 3 {
        return yw_begin_flow_seq(w)
    }
    mut ind = 0
    if w.meta[3] != 0 {
        w.meta[3] = 0
        let p = w.meta[0]
        if p >= w.cap { w.meta[2] = 8; return 8 }
        w.buf[p] = 10
        w.meta[0] = p + 1
        ind = w.indents[d - 1] + 2
    } else if d > 0 && w.modes[d - 1] == 2 {
        w.counts[d - 1] = w.counts[d - 1] + 1
        if yw_write_indent(w, w.indents[d - 1]) != 0 { return w.meta[2] }
        let p = w.meta[0]
        if p + 2 > w.cap { w.meta[2] = 8; return 8 }
        w.buf[p] = 45; w.buf[p + 1] = 32
        w.meta[0] = p + 2
        w.meta[4] = 1
        ind = w.indents[d - 1] + 2
    }
    w.modes[d] = 2
    w.indents[d] = ind
    w.counts[d] = 0
    w.meta[1] = d + 1
    return 0
}

pub fn yw_end_seq(mut w: YamlWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d <= 0 { w.meta[2] = 2; return 2 }
    if w.modes[d - 1] == 4 { return yw_end_flow_seq(w) }
    if w.counts[d - 1] == 0 {
        if w.meta[4] != 0 {
            w.meta[4] = 0
        } else if d > 1 {
            if yw_write_indent(w, w.indents[d - 1]) != 0 { return w.meta[2] }
        }
        let p = w.meta[0]
        if p + 3 > w.cap { w.meta[2] = 8; return 8 }
        w.buf[p] = 91; w.buf[p + 1] = 93; w.buf[p + 2] = 10
        w.meta[0] = p + 3
    }
    w.meta[1] = d - 1
    return 0
}

pub fn yw_begin_flow_map(mut w: YamlWriter) -> int {
    if yw_before_val(w) == 0 { return w.meta[2] }
    let d = w.meta[1]
    if d >= w.max_depth { w.meta[2] = 6; return 6 }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 123
    w.meta[0] = p + 1
    w.meta[4] = 0
    w.modes[d] = 3
    w.counts[d] = 0
    w.meta[1] = d + 1
    return 0
}

pub fn yw_end_flow_map(mut w: YamlWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d <= 0 { w.meta[2] = 2; return 2 }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 125
    w.meta[0] = p + 1
    w.meta[1] = d - 1
    return yw_after_scalar(w)
}

pub fn yw_begin_flow_seq(mut w: YamlWriter) -> int {
    if yw_before_val(w) == 0 { return w.meta[2] }
    let d = w.meta[1]
    if d >= w.max_depth { w.meta[2] = 6; return 6 }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 91
    w.meta[0] = p + 1
    w.meta[4] = 0
    w.modes[d] = 4
    w.counts[d] = 0
    w.meta[1] = d + 1
    return 0
}

pub fn yw_end_flow_seq(mut w: YamlWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d <= 0 { w.meta[2] = 2; return 2 }
    let p = w.meta[0]
    if p >= w.cap { w.meta[2] = 8; return 8 }
    w.buf[p] = 93
    w.meta[0] = p + 1
    w.meta[1] = d - 1
    return yw_after_scalar(w)
}

pub fn yw_null(mut w: YamlWriter) -> int {
    if yw_before_val(w) == 0 { return w.meta[2] }
    let p = w.meta[0]
    if p + 4 > w.cap { w.meta[2] = 8; return 8 }
    u8_put_le(w.buf, p, 4, 1819047278)
    w.meta[0] = p + 4
    return yw_after_scalar(w)
}

pub fn yw_bool(mut w: YamlWriter, v: int) -> int {
    if yw_before_val(w) == 0 { return w.meta[2] }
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
    return yw_after_scalar(w)
}

pub fn yw_i64(mut w: YamlWriter, v: int) -> int {
    if yw_before_val(w) == 0 { return w.meta[2] }
    let p = w.meta[0]
    if p + 24 > w.cap { w.meta[2] = 8; return 8 }
    let nw = u8_write_int(w.buf, p, v)
    if nw <= 0 { w.meta[2] = 8; return 8 }
    w.meta[0] = p + nw
    return yw_after_scalar(w)
}

fn yaml_is_finite_pos(x: float) -> int {
    if x != x { return 0 }
    if x > 0.0 && x * 0.5 == x { return 0 }
    return 1
}

fn yaml_write_f64_into(mut buf: u8_buf, p0: int, cap: int, v0: float) -> int {
    mut v = v0
    mut p = p0
    if v != v {
        if p + 4 > cap { return -8 }
        u8_put_le(buf, p, 4, 1851878958) // ".nan"
        return p + 4
    }
    if v == 0.0 {
        if p + 3 > cap { return -8 }
        buf[p] = 48; buf[p + 1] = 46; buf[p + 2] = 48
        return p + 3
    }
    mut neg = 0
    if v < 0.0 {
        neg = 1
        v = 0.0 - v
    }
    if yaml_is_finite_pos(v) == 0 {
        if neg != 0 {
            if p + 5 > cap { return -8 }
            buf[p] = 45; p += 1
        } else {
            if p + 4 > cap { return -8 }
        }
        u8_put_le(buf, p, 4, 1718511918) // ".inf"
        return p + 4
    }
    if neg != 0 {
        if p + 1 > cap { return -8 }
        buf[p] = 45; p += 1
    }

    if v >= 0.000001 && v < 1000000000000000.0 {
        let int_part = int(v)
        mut rem = v - float(int_part)
        let scale = 1000000000
        mut frac = int(rem * 1000000000.0 + 0.5)
        mut ip = int_part
        if frac >= scale { frac -= scale; ip += 1 }
        if p + 32 > cap { return -8 }
        let ni = u8_write_int(buf, p, ip)
        p += ni
        buf[p] = 46; p += 1
        if frac == 0 {
            buf[p] = 48
            return p + 1
        }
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
    if scaled >= 1000000000 { scaled /= 10; exp += 1 }
    if p + 32 > cap { return -8 }
    let lead = scaled / 100000000
    mut tail = scaled % 100000000
    buf[p] = 48 + lead; p += 1
    buf[p] = 46; p += 1
    if tail == 0 {
        buf[p] = 48; p += 1
    } else {
        mut digs = 8
        while tail > 0 && (tail % 10) == 0 { tail /= 10; digs -= 1 }
        mut j = digs - 1
        while j >= 0 {
            buf[p + j] = 48 + (tail % 10)
            tail /= 10
            j -= 1
        }
        p += digs
    }
    buf[p] = 101; p += 1
    let ne = u8_write_int(buf, p, exp)
    return p + ne
}

pub fn yw_f64(mut w: YamlWriter, v: float) -> int {
    if yw_before_val(w) == 0 { return w.meta[2] }
    let np = yaml_write_f64_into(w.buf, w.meta[0], w.cap, v)
    if np < 0 { w.meta[2] = 8; return 8 }
    w.meta[0] = np
    return yw_after_scalar(w)
}

fn yaml_hex_char(nibble: int) -> int {
    if nibble < 10 { return 48 + nibble }
    return 87 + nibble
}

// Checks whether src[off..off+n] requires double-quoting as a YAML scalar/key.
// Returns 0 if safe as plain YAML, 1 if double-quoting is required.
fn yaml_needs_quotes(src: u8_buf, off: int, n: int, is_flow: int, is_key: int) -> int {
    if n <= 0 { return 1 }
    let c0 = src[off]
    // Leading indicators or whitespace
    if c0 <= 32 || c0 == 34 || c0 == 39 || c0 == 35 || c0 == 38 || c0 == 42 ||
       c0 == 33 || c0 == 124 || c0 == 62 || c0 == 64 || c0 == 96 || c0 == 37 ||
       c0 == 123 || c0 == 125 || c0 == 91 || c0 == 93 || c0 == 44 || c0 == 63 ||
       c0 == 45 || c0 == 58 {
        return 1
    }
    if src[off + n - 1] <= 32 { return 1 }
    if src[off + n - 1] == 58 && is_key == 0 { return 1 }

    // Keywords that YAML 1.2 Core Schema parses as non-strings (~, null, true, false, .inf, .nan)
    if n == 1 && c0 == 126 { return 1 }
    if n == 4 {
        if c0 == 110 || c0 == 78 {
            if u8_eq(src, off, 4, "null") != 0 || u8_eq(src, off, 4, "Null") != 0 || u8_eq(src, off, 4, "NULL") != 0 { return 1 }
        } else if c0 == 116 || c0 == 84 {
            if u8_eq(src, off, 4, "true") != 0 || u8_eq(src, off, 4, "True") != 0 || u8_eq(src, off, 4, "TRUE") != 0 { return 1 }
        } else if c0 == 46 {
            if u8_eq(src, off, 4, ".nan") != 0 || u8_eq(src, off, 4, ".inf") != 0 { return 1 }
        }
    } else if n == 5 && (c0 == 102 || c0 == 70) {
        if u8_eq(src, off, 5, "false") != 0 || u8_eq(src, off, 5, "False") != 0 || u8_eq(src, off, 5, "FALSE") != 0 {
            return 1
        }
    }
    // Numbers starting with digit or '+' or '.'
    if (c0 >= 48 && c0 <= 57) || c0 == 43 || c0 == 46 {
        return 1
    }

    mut i = 0
    while i < n {
        let c = src[off + i]
        if c < 32 { return 1 }
        if c == 35 && i > 0 && src[off + i - 1] == 32 { return 1 }
        if c == 58 && i + 1 < n && src[off + i + 1] <= 32 { return 1 }
        if is_flow != 0 && (c == 44 || c == 91 || c == 93 || c == 123 || c == 125) { return 1 }
        i += 1
    }
    return 0
}

fn yw_emit_esc_byte(mut buf: u8_buf, p: int, cap: int, c: int) -> int {
    if c == 34 || c == 92 {
        if p + 2 > cap { return -8 }
        buf[p] = 92; buf[p + 1] = c
        return p + 2
    }
    if c == 10 {
        if p + 2 > cap { return -8 }
        buf[p] = 92; buf[p + 1] = 110
        return p + 2
    }
    if c == 13 {
        if p + 2 > cap { return -8 }
        buf[p] = 92; buf[p + 1] = 114
        return p + 2
    }
    if c == 9 {
        if p + 2 > cap { return -8 }
        buf[p] = 92; buf[p + 1] = 116
        return p + 2
    }
    if c == 8 {
        if p + 2 > cap { return -8 }
        buf[p] = 92; buf[p + 1] = 98
        return p + 2
    }
    if p + 6 > cap { return -8 }
    buf[p] = 92; buf[p + 1] = 117; buf[p + 2] = 48; buf[p + 3] = 48
    buf[p + 4] = yaml_hex_char(c >> 4)
    buf[p + 5] = yaml_hex_char(c & 15)
    return p + 6
}

fn yw_write_dquoted_span(mut w: YamlWriter, src: u8_buf, off: int, n: int) -> int {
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
            let wend = s + 8
            while s < wend {
                let c = src[s]
                if c < 32 || c == 34 || c == 92 {
                    let run = s - clean_start
                    if run > 0 {
                        if p + run > cap { w.meta[2] = 8; return 8 }
                        buf_copy(w.buf, p, src, clean_start, run)
                        p += run
                    }
                    p = yw_emit_esc_byte(w.buf, p, cap, c)
                    if p < 0 { w.meta[2] = 8; return 8 }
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
            p = yw_emit_esc_byte(w.buf, p, cap, c)
            if p < 0 { w.meta[2] = 8; return 8 }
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

pub fn yw_str_bytes(mut w: YamlWriter, src: u8_buf, off: int, n: int) -> int {
    if yw_before_val(w) == 0 { return w.meta[2] }
    let d = w.meta[1]
    let is_flow = d > 0 && w.modes[d - 1] >= 3
    if yaml_needs_quotes(src, off, n, is_flow, 0) == 0 {
        let p = w.meta[0]
        if p + n > w.cap { w.meta[2] = 8; return 8 }
        buf_copy(w.buf, p, src, off, n)
        w.meta[0] = p + n
        return yw_after_scalar(w)
    }
    let err = yw_write_dquoted_span(w, src, off, n)
    if err != 0 { return err }
    return yw_after_scalar(w)
}

pub fn yw_str(mut w: YamlWriter, s: str) -> int {
    if yw_before_val(w) == 0 { return w.meta[2] }
    let slen = len(s)
    let p = w.meta[0]
    if p + slen + 2 <= w.cap {
        let nw = u8_write_str(w.buf, p, s)
        let d = w.meta[1]
        let is_flow = d > 0 && w.modes[d - 1] >= 3
        if yaml_needs_quotes(w.buf, p, nw, is_flow, 0) == 0 {
            w.meta[0] = p + nw
            return yw_after_scalar(w)
        }
        if nw <= w.scratch_cap {
            buf_copy(w.scratch, 0, w.buf, p, nw)
            let err = yw_write_dquoted_span(w, w.scratch, 0, nw)
            if err != 0 { return err }
            return yw_after_scalar(w)
        }
        mut tmp = u8_buf(nw)
        buf_copy(tmp, 0, w.buf, p, nw)
        let err = yw_write_dquoted_span(w, tmp, 0, nw)
        if err != 0 { return err }
        return yw_after_scalar(w)
    }
    mut tmp = u8_buf(slen)
    let nw = u8_write_str(tmp, 0, s)
    let err = yw_write_dquoted_span(w, tmp, 0, nw)
    if err != 0 { return err }
    return yw_after_scalar(w)
}

// Emits a literal block scalar (`|` or `|-`) for multiline string src[off..off+n].
pub fn yw_block_str(mut w: YamlWriter, src: u8_buf, off: int, n: int) -> int {
    let d = w.meta[1]
    if d > 0 && w.modes[d - 1] >= 3 {
        return yw_str_bytes(w, src, off, n)
    }
    if yw_before_val(w) == 0 { return w.meta[2] }
    mut child_ind = 2
    if d > 0 { child_ind = w.indents[d - 1] + 2 }

    let has_trail_nl = n > 0 && src[off + n - 1] == 10
    let p0 = w.meta[0]
    if p0 + 3 > w.cap { w.meta[2] = 8; return 8 }
    w.buf[p0] = 124 // '|'
    mut p = p0 + 1
    if has_trail_nl == 0 {
        w.buf[p] = 45 // '-' (strip)
        p += 1
    }
    w.buf[p] = 10
    w.meta[0] = p + 1

    mut i = 0
    mut end_n = n
    if has_trail_nl != 0 { end_n = n - 1 }
    while i <= end_n {
        mut nl = u8_find_byte(src, off + i, off + end_n, 10)
        if nl < 0 { nl = off + end_n }
        let line_len = nl - (off + i)
        if line_len > 0 {
            if yw_write_indent(w, child_ind) != 0 { return w.meta[2] }
            let pw = w.meta[0]
            if pw + line_len > w.cap { w.meta[2] = 8; return 8 }
            buf_copy(w.buf, pw, src, off + i, line_len)
            w.meta[0] = pw + line_len
        }
        let pn = w.meta[0]
        if pn >= w.cap { w.meta[2] = 8; return 8 }
        w.buf[pn] = 10
        w.meta[0] = pn + 1
        i = (nl - off) + 1
        if line_len == 0 && i > end_n { break }
    }
    w.meta[4] = 0
    return 0
}

fn yw_before_key(mut w: YamlWriter) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let d = w.meta[1]
    if d <= 0 { w.meta[2] = 2; return 2 }
    let mode = w.modes[d - 1]
    if mode == 3 {
        // Flow map key
        if w.counts[d - 1] > 0 {
            let p = w.meta[0]
            if p + 2 > w.cap { w.meta[2] = 8; return 8 }
            w.buf[p] = 44; w.buf[p + 1] = 32
            w.meta[0] = p + 2
        }
        w.counts[d - 1] = w.counts[d - 1] + 1
        return 0
    }
    // Block map key
    if w.meta[4] != 0 {
        w.meta[4] = 0
    } else {
        if yw_write_indent(w, w.indents[d - 1]) != 0 { return w.meta[2] }
    }
    w.counts[d - 1] = w.counts[d - 1] + 1
    return 0
}

pub fn yw_key_raw(mut w: YamlWriter, key: str) -> int {
    let berr = yw_before_key(w)
    if berr != 0 { return berr }
    let klen = len(key)
    let p = w.meta[0]
    if p + klen + 2 > w.cap { w.meta[2] = 8; return 8 }
    let nw = u8_write_str(w.buf, p, key)
    w.buf[p + nw] = 58
    w.meta[0] = p + nw + 1
    w.meta[3] = 1
    return 0
}

pub fn yw_key_bytes(mut w: YamlWriter, src: u8_buf, off: int, n: int) -> int {
    let berr = yw_before_key(w)
    if berr != 0 { return berr }
    let d = w.meta[1]
    let is_flow = d > 0 && w.modes[d - 1] >= 3
    if yaml_needs_quotes(src, off, n, is_flow, 1) == 0 {
        let p = w.meta[0]
        if p + n + 1 > w.cap { w.meta[2] = 8; return 8 }
        buf_copy(w.buf, p, src, off, n)
        w.buf[p + n] = 58
        w.meta[0] = p + n + 1
    } else {
        let err = yw_write_dquoted_span(w, src, off, n)
        if err != 0 { return err }
        let p = w.meta[0]
        if p >= w.cap { w.meta[2] = 8; return 8 }
        w.buf[p] = 58
        w.meta[0] = p + 1
    }
    w.meta[3] = 1
    return 0
}

pub fn yw_key(mut w: YamlWriter, key: str) -> int {
    let berr = yw_before_key(w)
    if berr != 0 { return berr }
    let klen = len(key)
    let p = w.meta[0]
    if p + klen + 2 <= w.cap {
        let nw = u8_write_str(w.buf, p, key)
        let d = w.meta[1]
        let is_flow = d > 0 && w.modes[d - 1] >= 3
        if yaml_needs_quotes(w.buf, p, nw, is_flow, 1) == 0 {
            w.buf[p + nw] = 58
            w.meta[0] = p + nw + 1
            w.meta[3] = 1
            return 0
        }
        if nw <= w.scratch_cap {
            buf_copy(w.scratch, 0, w.buf, p, nw)
            let err = yw_write_dquoted_span(w, w.scratch, 0, nw)
            if err != 0 { return err }
        } else {
            mut tmp = u8_buf(nw)
            buf_copy(tmp, 0, w.buf, p, nw)
            let err = yw_write_dquoted_span(w, tmp, 0, nw)
            if err != 0 { return err }
        }
        let p2 = w.meta[0]
        if p2 >= w.cap { w.meta[2] = 8; return 8 }
        w.buf[p2] = 58
        w.meta[0] = p2 + 1
        w.meta[3] = 1
        return 0
    }
    w.meta[2] = 8
    return 8
}

// Serializes any YamlTape subtree iteratively into `w` (zero allocations for non-recursive).
// Saves/restores tape_modes/tape_ekeys around recursive alias-to-container calls.
fn yw_write_tape_at(mut w: YamlWriter, src: u8_buf, t: YamlTape, root_idx: int, base_depth: int) -> int {
    if w.meta[2] != 0 { return w.meta[2] }
    let rk = t.kinds[root_idx]
    mut stop = root_idx + 1
    if rk == 8 || rk == 10 { stop = t.a[root_idx] + 1 }
    mut sdepth = base_depth
    mut i = root_idx

    while i < stop {
        let k = t.kinds[i]
        if k == 9 {
            let err = yw_end_map(w)
            if err != 0 { return err }
            sdepth -= 1
            if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 11 {
            let err = yw_end_seq(w)
            if err != 0 { return err }
            sdepth -= 1
            if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 && w.tape_ekeys[sdepth - 1] != 0 {
            if k == 6 {
                let err = yw_key_bytes(w, src, t.a[i], t.b[i])
                if err != 0 { return err }
            } else {
                let err = yw_key_bytes(w, t.scratch, t.a[i], t.b[i])
                if err != 0 { return err }
            }
            w.tape_ekeys[sdepth - 1] = 0
        } else if k == 8 {
            let err = yw_begin_map(w)
            if err != 0 { return err }
            if sdepth >= w.max_depth { w.meta[2] = 6; return 6 }
            w.tape_modes[sdepth] = 1
            w.tape_ekeys[sdepth] = 1
            sdepth += 1
        } else if k == 10 {
            let err = yw_begin_seq(w)
            if err != 0 { return err }
            if sdepth >= w.max_depth { w.meta[2] = 6; return 6 }
            w.tape_modes[sdepth] = 2
            w.tape_ekeys[sdepth] = 0
            sdepth += 1
        } else if k == 1 {
            let err = yw_null(w)
            if err != 0 { return err }
            if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 2 {
            let err = yw_bool(w, 0)
            if err != 0 { return err }
            if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 3 {
            let err = yw_bool(w, 1)
            if err != 0 { return err }
            if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 4 {
            let err = yw_i64(w, t.a[i])
            if err != 0 { return err }
            if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 5 {
            let err = yw_f64(w, t.floats[t.a[i]])
            if err != 0 { return err }
            if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 6 {
            let err = yw_str_bytes(w, src, t.a[i], t.b[i])
            if err != 0 { return err }
            if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 7 {
            let err = yw_str_bytes(w, t.scratch, t.a[i], t.b[i])
            if err != 0 { return err }
            if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        } else if k == 12 {
            // Alias node: recursively serialize resolved target starting at `sdepth` so parent stack is preserved!
            let targ = yaml_tape_resolve(t, i)
            let tk = t.kinds[targ]
            if tk == 8 || tk == 10 {
                let err = yw_write_tape_at(w, src, t, targ, sdepth)
                if err != 0 { return err }
            } else if tk == 1 { yw_null(w) }
            else if tk == 2 { yw_bool(w, 0) }
            else if tk == 3 { yw_bool(w, 1) }
            else if tk == 4 { yw_i64(w, t.a[targ]) }
            else if tk == 5 { yw_f64(w, t.floats[t.a[targ]]) }
            else if tk == 6 { yw_str_bytes(w, src, t.a[targ], t.b[targ]) }
            else if tk == 7 { yw_str_bytes(w, t.scratch, t.a[targ], t.b[targ]) }
            if w.meta[2] != 0 { return w.meta[2] }
            if sdepth > base_depth && w.tape_modes[sdepth - 1] == 1 { w.tape_ekeys[sdepth - 1] = 1 }
        }
        i += 1
    }
    return w.meta[2]
}

pub fn yw_write_tape(mut w: YamlWriter, src: u8_buf, t: YamlTape, root_idx: int) -> int {
    return yw_write_tape_at(w, src, t, root_idx, 0)
}

