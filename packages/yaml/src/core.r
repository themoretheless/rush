// yaml — Ultra-Fast, Zero-Allocation Async & Parallel YAML 1.2 Library in Pure Rush 0.1.0
//
// Core components:
//   1. YAML 1.2 Core Schema + SWAR/NEON helpers (line scanner, plain/quoted/block scalars, flow)
//   2. YamlTape      — Flat Tape DOM with O(1) subtree skip, anchors/aliases, multi-doc zero-alloc reset
//   3. YamlReader    — On-demand pull parser decoding directly into fields (zero DOM allocs)
//   4. YamlWriter    — Reusable block & flow serializer with smart YAML quoting + block scalar support
//   5. Async & Parallel Multi-Document Streaming Engine:
//      - YamlRing4: 4-slot contention-free buffer ring (4 independent Mutex<u8_buf>)
//      - YamlDocStream: incremental zero-copy / carry-stitched multi-document YAML stream decoder
//      - Pipelined async multi-doc consumer/producer & async chunked serializer over Vyukov channels
//      - Multi-core `---`-partitioned parallel batch parser via spawn + await

// ---------------------------------------------------------------------------
// Node kinds & error codes
// ---------------------------------------------------------------------------

pub fn yaml_kind_null() -> int { return 1 }
pub fn yaml_kind_false() -> int { return 2 }
pub fn yaml_kind_true() -> int { return 3 }
pub fn yaml_kind_int() -> int { return 4 }
pub fn yaml_kind_float() -> int { return 5 }
pub fn yaml_kind_str_raw() -> int { return 6 }
pub fn yaml_kind_str_esc() -> int { return 7 }
pub fn yaml_kind_map_start() -> int { return 8 }
pub fn yaml_kind_map_end() -> int { return 9 }
pub fn yaml_kind_seq_start() -> int { return 10 }
pub fn yaml_kind_seq_end() -> int { return 11 }
pub fn yaml_kind_alias() -> int { return 12 }

pub fn yaml_ok() -> int { return 0 }
pub fn yaml_err_eof() -> int { return 1 }
pub fn yaml_err_syntax() -> int { return 2 }
pub fn yaml_err_indent() -> int { return 3 }
pub fn yaml_err_string() -> int { return 4 }
pub fn yaml_err_escape() -> int { return 5 }
pub fn yaml_err_depth() -> int { return 6 }
pub fn yaml_err_trailing() -> int { return 7 }
pub fn yaml_err_cap() -> int { return 8 }
pub fn yaml_err_type() -> int { return 9 }
pub fn yaml_err_alias() -> int { return 10 }

// ---------------------------------------------------------------------------
// Low-level NEON / SWAR & YAML 1.2 lexical helpers
// ---------------------------------------------------------------------------

fn yaml_skip_spaces(src: u8_buf, p0: int, end: int) -> int {
    mut p = p0
    while p < end && src[p] == 32 {
        p += 1
    }
    return p
}

fn yaml_skip_hs(src: u8_buf, p0: int, end: int) -> int {
    mut p = p0
    while p < end && (src[p] == 32 || src[p] == 9) {
        p += 1
    }
    return p
}

fn yaml_is_eol_byte(c: int) -> int {
    if c == 10 || c == 13 { return 1 }
    return 0
}

fn yaml_is_hs_or_eol(c: int) -> int {
    if c == 32 || c == 9 || c == 10 || c == 13 { return 1 }
    return 0
}

fn yaml_find_eol(src: u8_buf, p: int, end: int) -> int {
    let nl = u8_find_byte(src, p, end, 10)
    if nl < 0 { return end }
    return nl
}

// Skips from p past current line's '\n' (or to end).
fn yaml_after_eol(src: u8_buf, p: int, end: int) -> int {
    let nl = u8_find_byte(src, p, end, 10)
    if nl < 0 { return end }
    return nl + 1
}

fn yaml_is_doc_start_at(src: u8_buf, p: int, end: int) -> int {
    if p + 3 > end { return 0 }
    if src[p] != 45 || src[p + 1] != 45 || src[p + 2] != 45 { return 0 }
    if p + 3 == end { return 1 }
    return yaml_is_hs_or_eol(src[p + 3])
}

fn yaml_is_doc_end_at(src: u8_buf, p: int, end: int) -> int {
    if p + 3 > end { return 0 }
    if src[p] != 46 || src[p + 1] != 46 || src[p + 2] != 46 { return 0 }
    if p + 3 == end { return 1 }
    return yaml_is_hs_or_eol(src[p + 3])
}

fn yaml_is_seq_dash(src: u8_buf, p: int, end: int) -> int {
    if p >= end || src[p] != 45 { return 0 }
    if p + 1 == end { return 1 }
    return yaml_is_hs_or_eol(src[p + 1])
}

// NEON SIMD search for next line-start `---` marker at or after `start`.
// Returns index of '-' or -1 if not found.
pub fn yaml_find_doc_sep(src: u8_buf, start: int, end: int) -> int {
    mut p = start
    while p + 3 <= end {
        let hit = u8_find(src, p, end, "---")
        if hit < 0 { return -1 }
        let at_line_start = hit == 0 || src[hit - 1] == 10
        if at_line_start != 0 && yaml_is_doc_start_at(src, hit, end) != 0 {
            return hit
        }
        p = hit + 1
    }
    return -1
}

// Advances to next non-blank, non-comment content line (starting from line-start p0).
// Outputs in out_info:
//   out_info[0] = line_start
//   out_info[1] = content_pos (first non-space byte on line)
//   out_info[2] = indent column (content_pos - line_start)
//   out_info[3] = marker (0=normal, 1='---', 2='...', 3=EOF)
// Returns 0 on success or 3 (yaml_err_indent) if a tab leads indentation.
fn yaml_next_content_line(src: u8_buf, p0: int, end: int, mut out_info: i64_buf) -> int {
    mut ls = p0
    while ls < end {
        let p = yaml_skip_spaces(src, ls, end)
        if p >= end {
            out_info[0] = end
            out_info[1] = end
            out_info[2] = 0
            out_info[3] = 3
            return 0
        }
        let c = src[p]
        if c == 10 {
            ls = p + 1
        } else if c == 13 {
            if p + 1 < end && src[p + 1] == 10 { ls = p + 2 } else { ls = p + 1 }
        } else if c == 35 {
            ls = yaml_after_eol(src, p, end)
        } else if c == 9 {
            // Leading tab in indentation: only tolerated if rest of line is blank or comment
            let q = yaml_skip_hs(src, p, end)
            if q >= end || src[q] == 10 || src[q] == 13 || src[q] == 35 {
                ls = yaml_after_eol(src, q, end)
            } else {
                out_info[0] = ls
                out_info[1] = p
                return 3
            }
        } else {
            let ind = p - ls
            out_info[0] = ls
            out_info[1] = p
            out_info[2] = ind
            if ind == 0 && yaml_is_doc_start_at(src, p, end) != 0 {
                out_info[3] = 1
            } else if ind == 0 && yaml_is_doc_end_at(src, p, end) != 0 {
                out_info[3] = 2
            } else {
                out_info[3] = 0
            }
            return 0
        }
    }
    out_info[0] = end
    out_info[1] = end
    out_info[2] = 0
    out_info[3] = 3
    return 0
}

fn yaml_skip_inline_comment(src: u8_buf, p0: int, end: int) -> int {
    let p = yaml_skip_hs(src, p0, end)
    if p >= end || yaml_is_eol_byte(src[p]) != 0 || src[p] == 35 {
        return yaml_after_eol(src, p, end)
    }
    return -1
}

// Finds end of plain scalar/key before '#' comment (preceded by whitespace) or EOL, trimmed on right.
fn yaml_scan_plain_end(src: u8_buf, p0: int, end: int, stop_on_colon: int, in_flow: int) -> int {
    mut p = p0
    mut last_non_ws = p0
    while p < end {
        let c = src[p]
        if c == 10 || c == 13 { break }
        if c == 35 && p > p0 && (src[p - 1] == 32 || src[p - 1] == 9) { break }
        if in_flow != 0 && (c == 44 || c == 93 || c == 125 || c == 91 || c == 123) { break }
        if stop_on_colon != 0 && c == 58 {
            if p + 1 >= end || yaml_is_hs_or_eol(src[p + 1]) != 0 { break }
            if in_flow != 0 && (src[p + 1] == 44 || src[p + 1] == 93 || src[p + 1] == 125) { break }
        }
        if c != 32 && c != 9 {
            last_non_ws = p + 1
        }
        p += 1
    }
    return last_non_ws
}

// Checks whether the current line starting at p0 (after spaces) contains an unquoted/quoted mapping key `key: `.
// Returns byte index of ':' if found on this line, or -1 if this line is NOT a key: value entry.
fn yaml_find_line_colon(src: u8_buf, p0: int, end: int) -> int {
    if p0 >= end { return -1 }
    let c0 = src[p0]
    if c0 == 123 || c0 == 91 || c0 == 124 || c0 == 62 || c0 == 42 || c0 == 38 {
        return -1
    }
    if c0 == 34 {
        mut p = p0 + 1
        while p < end {
            let ch = src[p]
            if ch == 92 { p += 2 }
            else if ch == 34 {
                let q = yaml_skip_hs(src, p + 1, end)
                if q < end && src[q] == 58 && (q + 1 >= end || yaml_is_hs_or_eol(src[q + 1]) != 0) {
                    return q
                }
                return -1
            } else if yaml_is_eol_byte(ch) != 0 {
                return -1
            } else {
                p += 1
            }
        }
        return -1
    }
    if c0 == 39 {
        mut p = p0 + 1
        while p < end {
            let ch = src[p]
            if ch == 39 {
                if p + 1 < end && src[p + 1] == 39 {
                    p += 2
                } else {
                    let q = yaml_skip_hs(src, p + 1, end)
                    if q < end && src[q] == 58 && (q + 1 >= end || yaml_is_hs_or_eol(src[q + 1]) != 0) {
                        return q
                    }
                    return -1
                }
            } else if yaml_is_eol_byte(ch) != 0 {
                return -1
            } else {
                p += 1
            }
        }
        return -1
    }
    // Plain key scan up to end of line (SIMD u8_find_byte for ':')
    let eol = yaml_find_eol(src, p0, end)
    mut p = p0
    while p < eol {
        let col = u8_find_byte(src, p, eol, 58)
        if col < 0 { return -1 }
        // Check no " #" comment precedes this ':'
        mut h = p
        while h < col {
            let hc = src[h]
            if hc == 35 && h > p0 && (src[h - 1] == 32 || src[h - 1] == 9) { return -1 }
            h += 1
        }
        if col + 1 >= end || yaml_is_hs_or_eol(src[col + 1]) != 0 {
            return col
        }
        p = col + 1
    }
    return -1
}

fn yaml_hex_val(c: int) -> int {
    if c >= 48 && c <= 57 { return c - 48 }
    if c >= 65 && c <= 70 { return c - 55 }
    if c >= 97 && c <= 102 { return c - 87 }
    return -1
}

fn yaml_parse_hex_n(src: u8_buf, p: int, end: int, digits: int) -> int {
    if p + digits > end { return -1 }
    mut acc = 0
    mut i = 0
    while i < digits {
        let d = yaml_hex_val(src[p + i])
        if d < 0 { return -1 }
        acc = (acc << 4) + d
        i += 1
    }
    return acc
}

fn yaml_encode_utf8(cp: int, mut dst: u8_buf, off: int, cap: int) -> int {
    if cp < 128 {
        if off + 1 > cap { return -1 }
        dst[off] = cp
        return 1
    }
    if cp < 2048 {
        if off + 2 > cap { return -1 }
        dst[off] = 192 + (cp >> 6)
        dst[off + 1] = 128 + (cp & 63)
        return 2
    }
    if cp < 65536 {
        if off + 3 > cap { return -1 }
        dst[off] = 224 + (cp >> 12)
        dst[off + 1] = 128 + ((cp >> 6) & 63)
        dst[off + 2] = 128 + (cp & 63)
        return 3
    }
    if off + 4 > cap { return -1 }
    dst[off] = 240 + (cp >> 18)
    dst[off + 1] = 128 + ((cp >> 12) & 63)
    dst[off + 2] = 128 + ((cp >> 6) & 63)
    dst[off + 3] = 128 + (cp & 63)
    return 4
}

// NEON + 8-byte SWAR scan for double-quoted string starting at p (right after '"').
// Returns closing '"' index if clean (zero-copy valid!), -2 if backslash present, -1 on error.
fn yaml_scan_dquote_fast(src: u8_buf, p: int, end: int) -> int {
    let q = u8_find_byte(src, p, end, 34)
    if q < 0 { return -1 }

    let m01 = 72340172838076673
    let m20 = m01 * 32
    let m80 = m01 << 7
    let m5c = m01 * 92

    mut i = p
    let swar_end = q - 7
    while i < swar_end {
        let w = u8_le(src, i, 8)
        let ctrl = (w - m20) & (w ^ -1) & m80
        let xw = w ^ m5c
        let has_bs = (xw - m01) & (xw ^ -1) & m80
        if ctrl != 0 || has_bs != 0 {
            mut k = i
            while k < i + 8 {
                let c = src[k]
                if c == 92 { return -2 }
                if c < 32 { return -1 }
                k += 1
            }
        }
        i += 8
    }
    while i < q {
        let c = src[i]
        if c == 92 { return -2 }
        if c < 32 { return -1 }
        i += 1
    }
    return q
}

// YAML 1.2 double-quoted string unescape into dst[dst_off..dst_cap].
// Writes out_pair[0] = index right after closing '"', out_pair[1] = new dst_off.
fn yaml_unescape_dquote(
    src: u8_buf,
    start: int,
    end: int,
    mut dst: u8_buf,
    dst_off: int,
    dst_cap: int,
    mut out_pair: i64_buf
) -> int {
    mut p = start
    mut d = dst_off
    while p < end {
        let c = src[p]
        if c == 34 {
            out_pair[0] = p + 1
            out_pair[1] = d
            return 0
        }
        if c == 10 || c == 13 {
            // Line folding inside multiline double-quoted string
            mut q = yaml_skip_spaces(src, p + 1, end)
            if c == 13 && p + 1 < end && src[p + 1] == 10 {
                q = yaml_skip_spaces(src, p + 2, end)
            }
            if d >= dst_cap { out_pair[0] = p; return 8 }
            dst[d] = 32
            d += 1
            p = q
        } else if c < 32 && c != 9 {
            out_pair[0] = p
            return 4
        } else if c != 92 {
            if d >= dst_cap { out_pair[0] = p; return 8 }
            dst[d] = c
            d += 1
            p += 1
        } else {
            p += 1
            if p >= end { out_pair[0] = p; return 4 }
            let esc = src[p]
            p += 1
            if esc == 34 || esc == 92 || esc == 47 || esc == 32 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = esc
                d += 1
            } else if esc == 48 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = 0; d += 1
            } else if esc == 97 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = 7; d += 1
            } else if esc == 98 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = 8; d += 1
            } else if esc == 116 || esc == 9 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = 9; d += 1
            } else if esc == 110 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = 10; d += 1
            } else if esc == 118 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = 11; d += 1
            } else if esc == 102 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = 12; d += 1
            } else if esc == 114 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = 13; d += 1
            } else if esc == 101 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = 27; d += 1
            } else if esc == 120 {
                let cp = yaml_parse_hex_n(src, p, end, 2)
                if cp < 0 { out_pair[0] = p; return 5 }
                p += 2
                let nw = yaml_encode_utf8(cp, dst, d, dst_cap)
                if nw < 0 { out_pair[0] = p; return 8 }
                d += nw
            } else if esc == 117 {
                let u1 = yaml_parse_hex_n(src, p, end, 4)
                if u1 < 0 { out_pair[0] = p; return 5 }
                p += 4
                mut cp = u1
                if u1 >= 55296 && u1 <= 56319 {
                    if p + 6 > end || src[p] != 92 || src[p + 1] != 117 {
                        out_pair[0] = p; return 5
                    }
                    let u2 = yaml_parse_hex_n(src, p + 2, end, 4)
                    if u2 < 56320 || u2 > 57343 {
                        out_pair[0] = p; return 5
                    }
                    p += 6
                    cp = 65536 + ((u1 - 55296) << 10) + (u2 - 56320)
                } else if u1 >= 56320 && u1 <= 57343 {
                    out_pair[0] = p; return 5
                }
                let nw = yaml_encode_utf8(cp, dst, d, dst_cap)
                if nw < 0 { out_pair[0] = p; return 8 }
                d += nw
            } else if esc == 85 {
                let cp = yaml_parse_hex_n(src, p, end, 8)
                if cp < 0 || cp > 1114111 || (cp >= 55296 && cp <= 57343) {
                    out_pair[0] = p; return 5
                }
                p += 8
                let nw = yaml_encode_utf8(cp, dst, d, dst_cap)
                if nw < 0 { out_pair[0] = p; return 8 }
                d += nw
            } else {
                out_pair[0] = p - 1
                return 5
            }
        }
    }
    out_pair[0] = p
    return 4
}

// Single-quoted string parser starting at start (right after opening '\'').
// Fast path checks if no doubled "''" exists -> zero-copy!
// Writes out_pair: [0]=next_pos after closing '\'', [1]=off (in src or dst), [2]=len, [3]=in_scratch (0 or 1).
fn yaml_parse_squote(
    src: u8_buf,
    start: int,
    end: int,
    mut dst: u8_buf,
    dst_off: int,
    dst_cap: int,
    mut out_pair: i64_buf
) -> int {
    let q0 = u8_find_byte(src, start, end, 39)
    if q0 < 0 {
        out_pair[0] = start
        return 4
    }
    // Check if closing quote is NOT doubled "''" and contains no newlines
    let nl = u8_find_byte(src, start, q0, 10)
    if nl < 0 && (q0 + 1 >= end || src[q0 + 1] != 39) {
        out_pair[0] = q0 + 1
        out_pair[1] = start
        out_pair[2] = q0 - start
        out_pair[3] = 0
        return 0
    }
    mut p = start
    mut d = dst_off
    while p < end {
        let c = src[p]
        if c == 39 {
            if p + 1 < end && src[p + 1] == 39 {
                if d >= dst_cap { out_pair[0] = p; return 8 }
                dst[d] = 39
                d += 1
                p += 2
            } else {
                out_pair[0] = p + 1
                out_pair[1] = dst_off
                out_pair[2] = d - dst_off
                out_pair[3] = 1
                return 0
            }
        } else if c == 10 || c == 13 {
            mut q = yaml_skip_spaces(src, p + 1, end)
            if c == 13 && p + 1 < end && src[p + 1] == 10 {
                q = yaml_skip_spaces(src, p + 2, end)
            }
            if d >= dst_cap { out_pair[0] = p; return 8 }
            dst[d] = 32
            d += 1
            p = q
        } else {
            if d >= dst_cap { out_pair[0] = p; return 8 }
            dst[d] = c
            d += 1
            p += 1
        }
    }
    out_pair[0] = p
    return 4
}

// Scan-only YAML double-quoted string validator (no scratch writes).
fn yaml_is_simple_escape(c: int) -> int {
    if c == 34 || c == 92 || c == 47 || c == 32 || c == 9 { return 1 }
    // 0 a b e f n r t v
    if c == 48 || c == 97 || c == 98 || c == 101 || c == 102 || c == 110 || c == 114 || c == 116 || c == 118 { return 1 }
    return 0
}

fn yaml_validate_dquote(src: u8_buf, start: int, end: int, mut out_pair: i64_buf) -> int {
    mut p = start
    while p < end {
        let c = src[p]
        if c == 34 {
            out_pair[0] = p + 1
            return 0
        }
        if c < 32 && c != 9 && c != 10 && c != 13 {
            out_pair[0] = p
            return 4
        }
        if c == 92 {
            p += 1
            if p >= end { out_pair[0] = p; return 4 }
            let esc = src[p]
            p += 1
            // Accept exactly what the decoder accepts
            mut cp = 0
            if esc == 120 {
                cp = yaml_parse_hex_n(src, p, end, 2)
                p += 2
            } else if esc == 117 {
                cp = yaml_parse_hex_n(src, p, end, 4)
                p += 4
                if cp >= 55296 && cp <= 56319 {
                    if p + 6 > end || src[p] != 92 || src[p + 1] != 117 { out_pair[0] = p; return 5 }
                    let lo = yaml_parse_hex_n(src, p + 2, end, 4)
                    if lo < 56320 || lo > 57343 { out_pair[0] = p; return 5 }
                    p += 6
                    cp = 0
                }
            } else if esc == 85 {
                cp = yaml_parse_hex_n(src, p, end, 8)
                p += 8
            } else if yaml_is_simple_escape(esc) == 0 {
                out_pair[0] = p
                return 5
            }
            if cp < 0 || cp > 1114111 || (cp >= 55296 && cp <= 57343) { out_pair[0] = p; return 5 }
        } else {
            p += 1
        }
    }
    out_pair[0] = p
    return 4
}

// Scan-only YAML single-quoted string validator (no scratch writes).
fn yaml_validate_squote(src: u8_buf, start: int, end: int, mut out_pair: i64_buf) -> int {
    mut p = start
    while p < end {
        if src[p] == 39 {
            if p + 1 < end && src[p + 1] == 39 { p += 2 }
            else { out_pair[0] = p + 1; return 0 }
        } else {
            p += 1
        }
    }
    out_pair[0] = p
    return 4
}

fn yaml_pow10(exp_abs: int) -> float {
    if exp_abs <= 11 {
        if exp_abs <= 5 {
            if exp_abs == 0 { return 1.0 }
            if exp_abs == 1 { return 10.0 }
            if exp_abs == 2 { return 100.0 }
            if exp_abs == 3 { return 1000.0 }
            if exp_abs == 4 { return 10000.0 }
            return 100000.0
        }
        if exp_abs == 6 { return 1000000.0 }
        if exp_abs == 7 { return 10000000.0 }
        if exp_abs == 8 { return 100000000.0 }
        if exp_abs == 9 { return 1000000000.0 }
        if exp_abs == 10 { return 10000000000.0 }
        return 100000000000.0
    }
    if exp_abs <= 22 {
        if exp_abs == 12 { return 1000000000000.0 }
        if exp_abs == 13 { return 10000000000000.0 }
        if exp_abs == 14 { return 100000000000000.0 }
        if exp_abs == 15 { return 1000000000000000.0 }
        if exp_abs == 16 { return 10000000000000000.0 }
        if exp_abs == 17 { return 100000000000000000.0 }
        if exp_abs == 18 { return 1000000000000000000.0 }
        if exp_abs == 19 { return 10000000000000000000.0 }
        if exp_abs == 20 { return 100000000000000000000.0 }
        if exp_abs == 21 { return 1000000000000000000000.0 }
        return 10000000000000000000000.0
    }
    mut res = 1.0
    mut base = 10.0
    mut e = exp_abs
    while e > 0 {
        if (e & 1) != 0 { res *= base }
        e = e >> 1
        if e > 0 { base *= base }
    }
    return res
}

// YAML 1.2 Core Schema plain scalar classifier on src[start..end].
// Outputs:
//   out_num[0] = kind (1=null, 2=false, 3=true, 4=int, 5=float, 6=str_raw)
//   out_num[1] = i64 val (when kind == 4)
//   out_f[0]   = f64 val (when kind == 4 or 5)
fn yaml_classify_plain(src: u8_buf, start: int, end: int, mut out_num: i64_buf, mut out_f: f64_buf) -> int {
    let n = end - start
    if n <= 0 {
        out_num[0] = 1
        return 1
    }
    let ch0 = src[start]
    if n == 1 && ch0 == 126 {
        // "~"
        out_num[0] = 1
        return 1
    }
    // First-byte dispatch for YAML 1.2 Core Schema keywords
    if n == 4 {
        if ch0 == 110 || ch0 == 78 {
            if u8_eq(src, start, 4, "null") != 0 || u8_eq(src, start, 4, "Null") != 0 || u8_eq(src, start, 4, "NULL") != 0 {
                out_num[0] = 1; return 1
            }
        } else if ch0 == 116 || ch0 == 84 {
            if u8_eq(src, start, 4, "true") != 0 || u8_eq(src, start, 4, "True") != 0 || u8_eq(src, start, 4, "TRUE") != 0 {
                out_num[0] = 3; return 3
            }
        } else if ch0 == 46 {
            if u8_eq(src, start, 4, ".nan") != 0 || u8_eq(src, start, 4, ".NaN") != 0 || u8_eq(src, start, 4, ".NAN") != 0 {
                out_num[0] = 5; out_f[0] = 0.0 / 0.0; return 5
            }
            if u8_eq(src, start, 4, ".inf") != 0 || u8_eq(src, start, 4, ".Inf") != 0 || u8_eq(src, start, 4, ".INF") != 0 {
                out_num[0] = 5; out_f[0] = 1.0 / 0.0; return 5
            }
        }
    } else if n == 5 {
        if ch0 == 102 || ch0 == 70 {
            if u8_eq(src, start, 5, "false") != 0 || u8_eq(src, start, 5, "False") != 0 || u8_eq(src, start, 5, "FALSE") != 0 {
                out_num[0] = 2; return 2
            }
        } else if ch0 == 43 {
            if u8_eq(src, start, 5, "+.inf") != 0 || u8_eq(src, start, 5, "+.Inf") != 0 || u8_eq(src, start, 5, "+.INF") != 0 {
                out_num[0] = 5; out_f[0] = 1.0 / 0.0; return 5
            }
        } else if ch0 == 45 {
            if u8_eq(src, start, 5, "-.inf") != 0 || u8_eq(src, start, 5, "-.Inf") != 0 || u8_eq(src, start, 5, "-.INF") != 0 {
                out_num[0] = 5; out_f[0] = -1.0 / 0.0; return 5
            }
        }
    }

    // Fast reject: only digits, '+', '-', '.' can start a YAML number
    if (ch0 < 48 || ch0 > 57) && ch0 != 45 && ch0 != 43 && ch0 != 46 {
        out_num[0] = 6
        return 6
    }

    // Hex 0x... / Octal 0o... (YAML 1.2 Core Schema: unsigned prefix)
    if n >= 3 && ch0 == 48 {
        let ch1 = src[start + 1]
        if ch1 == 120 {
            mut hv = 0
            mut ok = 1
            mut idx = start + 2
            while idx < end {
                let d = yaml_hex_val(src[idx])
                if d < 0 || hv > 576460752303423487 { ok = 0; break }
                hv = (hv << 4) + d
                idx += 1
            }
            if ok != 0 {
                out_num[0] = 4; out_num[1] = hv; out_f[0] = float(hv)
                return 4
            }
            out_num[0] = 6
            return 6
        }
        if ch1 == 111 {
            mut ov = 0
            mut ok = 1
            mut idx = start + 2
            while idx < end {
                let d = src[idx] - 48
                if d < 0 || d > 7 || ov > 1152921504606846975 { ok = 0; break }
                ov = (ov << 3) + d
                idx += 1
            }
            if ok != 0 {
                out_num[0] = 4; out_num[1] = ov; out_f[0] = float(ov)
                return 4
            }
            out_num[0] = 6
            return 6
        }
    }

    // Signed/unsigned decimal integer or float (single-pass mantissa + exponent)
    mut p = start
    mut neg = 0
    if ch0 == 45 { neg = 1; p += 1 }
    else if ch0 == 43 { p += 1 }
    if p >= end { out_num[0] = 6; return 6 }

    let c0 = src[p]
    if (c0 < 48 || c0 > 57) && c0 != 46 {
        out_num[0] = 6
        return 6
    }

    mut ival = 0
    mut overflow = 0
    mut has_int_digits = 0
    mut mant = 0
    mut digits = 0
    mut exp10 = 0
    mut leading = 1
    while p < end {
        let d = src[p] - 48
        if d < 0 || d > 9 { break }
        has_int_digits = 1
        if overflow == 0 {
            if ival < 0 || ival > 922337203685477580 {
                overflow = 1
            } else if ival == 922337203685477580 {
                if neg == 0 && d > 7 { overflow = 1 }
                if neg != 0 && d > 8 { overflow = 1 }
            }
            if overflow == 0 {
                if neg != 0 && ival == 922337203685477580 && d == 8 {
                    ival = -9223372036854775807 - 1
                } else {
                    ival = ival * 10 + d
                }
            }
        }
        if leading != 0 && d == 0 {
            // skip leading zero
        } else {
            leading = 0
            if digits < 18 { mant = mant * 10 + d; digits += 1 }
            else { exp10 += 1 }
        }
        p += 1
    }

    if p == end && has_int_digits != 0 && overflow == 0 {
        mut fi = ival
        if neg != 0 && fi > 0 { fi = 0 - fi }
        out_num[0] = 4
        out_num[1] = fi
        out_f[0] = float(fi)
        return 4
    }

    mut is_float = 0
    if p < end && src[p] == 46 {
        is_float = 1
        p += 1
        mut has_frac = 0
        while p < end {
            let d = src[p] - 48
            if d < 0 || d > 9 { break }
            has_frac = 1
            if leading != 0 && d == 0 {
                exp10 -= 1
            } else {
                leading = 0
                if digits < 18 { mant = mant * 10 + d; digits += 1; exp10 -= 1 }
            }
            p += 1
        }
        if has_int_digits == 0 && has_frac == 0 {
            out_num[0] = 6
            return 6
        }
    }

    if has_int_digits == 0 && is_float == 0 {
        out_num[0] = 6
        return 6
    }

    mut exp_neg = 0
    mut exp_val = 0
    if p < end && (src[p] == 101 || src[p] == 69) {
        is_float = 1
        p += 1
        if p < end && (src[p] == 43 || src[p] == 45) {
            if src[p] == 45 { exp_neg = 1 }
            p += 1
        }
        if p >= end || src[p] < 48 || src[p] > 57 {
            out_num[0] = 6
            return 6
        }
        while p < end && src[p] >= 48 && src[p] <= 57 {
            if exp_val < 1000000 { exp_val = exp_val * 10 + (src[p] - 48) }
            p += 1
        }
    }

    if p != end {
        out_num[0] = 6
        return 6
    }

    if exp_neg != 0 { exp10 -= exp_val } else { exp10 += exp_val }

    mut fv = float(mant)
    if mant == 0 {
        fv = 0.0
    } else if exp10 > 0 {
        if exp10 > 308 { out_num[0] = 5; out_f[0] = 1.0 / 0.0; if neg != 0 { out_f[0] = -1.0 / 0.0 }; return 5 }
        fv = fv * yaml_pow10(exp10)
    } else if exp10 < 0 {
        let en = 0 - exp10
        if en > 342 { fv = 0.0 }
        else if en > 308 { fv = fv / yaml_pow10(308) / yaml_pow10(en - 308) }
        else { fv = fv / yaml_pow10(en) }
    }
    if neg != 0 { fv = 0.0 - fv }
    out_num[0] = 5
    out_f[0] = fv
    return 5
}

// Parses a YAML block scalar ('|' literal or '>' folded) starting at p0 (on '|' or '>').
// Writes:
//   out_pair[0] = line_start after block scalar ends
//   out_pair[1] = scratch end offset
// Returns 0 on success or error code > 0.
fn yaml_parse_block_scalar(
    src: u8_buf,
    p0: int,
    end: int,
    parent_indent: int,
    mut dst: u8_buf,
    dst_off: int,
    dst_cap: int,
    mut out_pair: i64_buf
) -> int {
    let style = src[p0]
    let folded = style == 62
    mut p = p0 + 1
    // Chomping: 0 = clip, 1 = strip ('-'), 2 = keep ('+')
    mut chomp = 0
    mut explicit_indent = 0

    while p < end && yaml_is_eol_byte(src[p]) == 0 {
        let c = src[p]
        if c == 45 {
            if chomp != 0 { out_pair[0] = p; return 2 }
            chomp = 1; p += 1
        } else if c == 43 {
            if chomp != 0 { out_pair[0] = p; return 2 }
            chomp = 2; p += 1
        } else if c >= 49 && c <= 57 {
            if explicit_indent != 0 { out_pair[0] = p; return 2 }
            explicit_indent = c - 48; p += 1
        } else if c == 32 || c == 9 {
            let nx = yaml_skip_inline_comment(src, p, end)
            if nx < 0 { out_pair[0] = p; return 2 }
            p = nx - 1
            if src[p] == 10 { p += 1 }
            break
        } else {
            out_pair[0] = p
            return 2
        }
    }
    if p < end && src[p] == 13 { p += 1 }
    if p < end && src[p] == 10 { p += 1 }

    mut block_indent = -1
    if explicit_indent > 0 {
        block_indent = parent_indent + explicit_indent
    }

    mut d = dst_off
    mut pending_nls = 0
    mut prev_was_normal = 0
    mut ls = p

    while ls < end {
        mut cpos = yaml_skip_spaces(src, ls, end)
        let sp_count = cpos - ls
        if cpos < end && src[cpos] == 9 && block_indent < 0 {
            out_pair[0] = cpos
            return 3
        }
        let is_blank = cpos >= end || yaml_is_eol_byte(src[cpos]) != 0
        if is_blank != 0 {
            if block_indent >= 0 && sp_count > block_indent {
                // Spaces beyond block_indent are preserved as blank line content
                mut k = 0
                while k < pending_nls {
                    if d >= dst_cap { out_pair[0] = ls; return 8 }
                    dst[d] = 10; d += 1
                    k += 1
                }
                pending_nls = 0
                let extra = sp_count - block_indent
                if d + extra > dst_cap { out_pair[0] = ls; return 8 }
                mut s = 0
                while s < extra { dst[d + s] = 32; s += 1 }
                d += extra
                pending_nls = 1
                prev_was_normal = 0
            } else {
                pending_nls += 1
            }
            ls = yaml_after_eol(src, cpos, end)
        } else {
            if block_indent < 0 {
                if sp_count <= parent_indent {
                    // Empty block scalar, dedented immediately
                    break
                }
                block_indent = sp_count
            } else {
                if sp_count < block_indent {
                    break
                }
            }
            if sp_count == 0 && (yaml_is_doc_start_at(src, cpos, end) != 0 || yaml_is_doc_end_at(src, cpos, end) != 0) {
                break
            }
            let eol = yaml_find_eol(src, ls, end)
            let line_start_content = ls + block_indent
            mut content_end = eol
            if content_end > line_start_content && src[content_end - 1] == 13 {
                content_end -= 1
            }
            let extra_indent = sp_count - block_indent
            let is_more_indented = extra_indent > 0 || src[cpos] == 9

            if folded != 0 && prev_was_normal != 0 && is_more_indented == 0 && pending_nls == 1 {
                if d >= dst_cap { out_pair[0] = ls; return 8 }
                dst[d] = 32
                d += 1
            } else if d > dst_off || pending_nls > 0 {
                mut n_emit = pending_nls
                if folded != 0 && prev_was_normal != 0 && n_emit > 1 && is_more_indented == 0 {
                    n_emit -= 1
                }
                mut k = 0
                while k < n_emit {
                    if d >= dst_cap { out_pair[0] = ls; return 8 }
                    dst[d] = 10; d += 1
                    k += 1
                }
            }
            pending_nls = 0

            let clen = content_end - line_start_content
            if clen > 0 {
                if d + clen > dst_cap { out_pair[0] = ls; return 8 }
                buf_copy(dst, d, src, line_start_content, clen)
                d += clen
            }
            pending_nls = 1
            prev_was_normal = is_more_indented == 0
            ls = eol
            if ls < end && src[ls] == 10 { ls += 1 }
        }
    }

    // Apply chomping to trailing newlines
    if chomp == 1 {
        // strip ('-'): keep nothing
    } else if chomp == 2 {
        // keep ('+'): emit all pending_nls
        mut k = 0
        while k < pending_nls {
            if d >= dst_cap { out_pair[0] = ls; return 8 }
            dst[d] = 10; d += 1
            k += 1
        }
    } else {
        // clip (default): single trailing '\n' only if scalar had any content lines
        if d > dst_off && pending_nls > 0 {
            if d >= dst_cap { out_pair[0] = ls; return 8 }
            dst[d] = 10; d += 1
        }
    }

    out_pair[0] = ls
    out_pair[1] = d
    return 0
}

