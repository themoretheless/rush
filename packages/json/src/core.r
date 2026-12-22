use collections

// json — Ultra-Fast, Zero-Allocation Async & Parallel JSON Library in Pure Rush 0.1.0
//
// Core components:
//   1. Fast SWAR / NEON helpers (whitespace, 8-byte string validation, literal checks, exact numbers)
//   2. JsonTape   — Flat simdjson-style Tape DOM with O(1) subtree skip and zero-alloc reset
//   3. JsonReader — On-demand pull parser decoding directly into user structs/fields (zero DOM allocs)
//   4. JsonWriter — Reusable buffer serializer with SWAR escaping and u8_put_le literal writes
//   5. Async & Parallel Streaming Engine:
//      - JsonRing4: 4-slot contention-free buffer ring (4 independent Mutex<u8_buf>)
//      - JsonNdjsonStream: incremental cross-chunk NDJSON parser with carry buffer
//      - Pipelined async NDJSON stream consumer/producer & async chunked serializer via Vyukov channels
//      - Multi-core newline-partitioned parallel NDJSON batch parser via spawn + await

// ---------------------------------------------------------------------------
// Node kinds & error codes
// ---------------------------------------------------------------------------

pub fn json_kind_null() -> int { return 1 }
pub fn json_kind_false() -> int { return 2 }
pub fn json_kind_true() -> int { return 3 }
pub fn json_kind_int() -> int { return 4 }
pub fn json_kind_float() -> int { return 5 }
pub fn json_kind_str_raw() -> int { return 6 }
pub fn json_kind_str_esc() -> int { return 7 }
pub fn json_kind_obj_start() -> int { return 8 }
pub fn json_kind_obj_end() -> int { return 9 }
pub fn json_kind_arr_start() -> int { return 10 }
pub fn json_kind_arr_end() -> int { return 11 }

pub fn json_ok() -> int { return 0 }
pub fn json_err_eof() -> int { return 1 }
pub fn json_err_syntax() -> int { return 2 }
pub fn json_err_number() -> int { return 3 }
pub fn json_err_string() -> int { return 4 }
pub fn json_err_escape() -> int { return 5 }
pub fn json_err_depth() -> int { return 6 }
pub fn json_err_trailing() -> int { return 7 }
pub fn json_err_cap() -> int { return 8 }
pub fn json_err_type() -> int { return 9 }

// ---------------------------------------------------------------------------
// Low-level SWAR / NEON helpers & RFC 8259 primitives
// ---------------------------------------------------------------------------

fn json_skip_ws(src: u8_buf, p0: int, end: int) -> int {
    mut p = p0
    if p < end && src[p] > 32 { return p }
    while p < end {
        let c = src[p]
        if c == 32 || c == 10 || c == 13 || c == 9 {
            p += 1
        } else {
            return p
        }
    }
    return p
}

// Scans string contents starting at p (right after opening '"') up to closing '"'.
// Uses NEON u8_find_byte(src, p, end, 34) + 8-byte SWAR validation for '< 0x20' and '\\'.
// Note: u8_find_byte stops at first '"'; if a backslash precedes '"' inside the chunk
// (like \"), SWAR catches the '\\' in [p, q) and returns -2 so the escape decoder runs cleanly.
// Returns:
//   >= 0 : index of closing '"' (clean unescaped string, zero-copy valid!)
//   -2   : backslash found before closing '"' (needs json_unescape_into)
//   -1   : syntax/string error (unterminated or raw control byte < 0x20)
fn json_scan_str_fast(src: u8_buf, p: int, end: int) -> int {
    let q = u8_find_byte(src, p, end, 34)
    if q < 0 { return -1 }

    let m01 = 72340172838076673
    let m20 = m01 * 32
    let m80 = m01 << 7
    let m5c = m01 * 92

    mut i = p
    // A high bit anywhere in the span triggers strict validation. A
    // code point may cross the boundary between words or into the tail.
    mut seen = 0
    let swar_end = q - 7
    while i < swar_end {
        let w = u8_le(src, i, 8)
        seen |= w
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
        seen |= c
        if c == 92 { return -2 }
        if c < 32 { return -1 }
        i += 1
    }
    if (seen & m80) != 0 && !utf8_valid_bytes(src, p, q - p) { return -1 }
    return q
}

fn json_hex_val(c: int) -> int {
    if c >= 48 && c <= 57 { return c - 48 }
    if c >= 65 && c <= 70 { return c - 55 }
    if c >= 97 && c <= 102 { return c - 87 }
    return -1
}

fn json_parse_hex4(src: u8_buf, p: int, end: int) -> int {
    if p + 4 > end { return -1 }
    let d0 = json_hex_val(src[p])
    let d1 = json_hex_val(src[p + 1])
    let d2 = json_hex_val(src[p + 2])
    let d3 = json_hex_val(src[p + 3])
    if d0 < 0 || d1 < 0 || d2 < 0 || d3 < 0 { return -1 }
    return (d0 << 12) + (d1 << 8) + (d2 << 4) + d3
}

fn json_encode_utf8(cp: int, mut dst: u8_buf, off: int, cap: int) -> int {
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

// Escapes use ASCII bytes. Validate the original span once the true
// closing quote is known. The escape decoder handles UTF-16 pairs.
fn json_finish_escaped_str(src: u8_buf, start: int, q: int, mut out_next: i64_buf) -> int {
    if !utf8_valid_bytes(src, start, q - start) {
        out_next[0] = start
        return json_err_string()
    }
    out_next[0] = q + 1
    return 0
}

// Scan-only RFC 8259 escaped string validator (no scratch writes, no err_cap).
// Starts at start (right after opening '"'). Sets out_next[0] to index right after closing '"'.
fn json_validate_escaped_str(src: u8_buf, start: int, end: int, mut out_next: i64_buf) -> int {
    mut p = start
    while p < end {
        let c = src[p]
        if c == 34 {
            return json_finish_escaped_str(src, start, p, out_next)
        }
        if c < 32 {
            out_next[0] = p
            return 4
        }
        if c != 92 {
            p += 1
        } else {
            p += 1
            if p >= end { out_next[0] = p; return 4 }
            let esc = src[p]
            p += 1
            if esc == 34 || esc == 92 || esc == 47 || esc == 98 || esc == 102 || esc == 110 || esc == 114 || esc == 116 {
                // valid single-char escape
            } else if esc == 117 {
                let u1 = json_parse_hex4(src, p, end)
                if u1 < 0 { out_next[0] = p; return 5 }
                p += 4
                if u1 >= 55296 && u1 <= 56319 {
                    if p + 6 > end || src[p] != 92 || src[p + 1] != 117 { out_next[0] = p; return 5 }
                    let u2 = json_parse_hex4(src, p + 2, end)
                    if u2 < 56320 || u2 > 57343 { out_next[0] = p; return 5 }
                    p += 6
                } else if u1 >= 56320 && u1 <= 57343 {
                    out_next[0] = p
                    return 5
                }
            } else {
                out_next[0] = p - 1
                return 5
            }
        }
    }
    out_next[0] = p
    return 4
}

// Decodes escaped JSON string starting at start (right after opening '"').
// Writes: out_next[0] = index right after closing '"'
//         out_next[1] = new dst_off after unescaped bytes
// Returns json_ok() (0) on success or error code > 0.
fn json_unescape_into(
    src: u8_buf,
    start: int,
    end: int,
    mut dst: u8_buf,
    dst_off: int,
    dst_cap: int,
    mut out_next: i64_buf
) -> int {
    mut p = start
    mut d = dst_off
    while p < end {
        let run0 = p
        while p < end {
            let rc = src[p]
            if rc == 34 || rc == 92 || rc < 32 { break }
            p += 1
        }
        let rlen = p - run0
        if rlen > 0 {
            if d + rlen > dst_cap { out_next[0] = run0; return 8 }
            buf_copy(dst, d, src, run0, rlen)
            d += rlen
        }
        if p >= end { break }
        let c = src[p]
        if c == 34 {
            let err = json_finish_escaped_str(src, start, p, out_next)
            if err != 0 { return err }
            out_next[1] = d
            return 0
        }
        if c < 32 {
            out_next[0] = p
            return 4
        }
        // c == 92 ('\\')
        p += 1
        if p >= end {
            out_next[0] = p
            return 4
        }
        let esc = src[p]
        p += 1
        if esc == 34 || esc == 92 || esc == 47 {
            if d >= dst_cap { out_next[0] = p; return 8 }
            dst[d] = esc
            d += 1
        } else if esc == 98 {
            if d >= dst_cap { out_next[0] = p; return 8 }
            dst[d] = 8
            d += 1
        } else if esc == 102 {
            if d >= dst_cap { out_next[0] = p; return 8 }
            dst[d] = 12
            d += 1
        } else if esc == 110 {
            if d >= dst_cap { out_next[0] = p; return 8 }
            dst[d] = 10
            d += 1
        } else if esc == 114 {
            if d >= dst_cap { out_next[0] = p; return 8 }
            dst[d] = 13
            d += 1
        } else if esc == 116 {
            if d >= dst_cap { out_next[0] = p; return 8 }
            dst[d] = 9
            d += 1
        } else if esc == 117 {
            let u1 = json_parse_hex4(src, p, end)
            if u1 < 0 {
                out_next[0] = p
                return 5
            }
            p += 4
            mut cp = u1
            if u1 >= 55296 && u1 <= 56319 {
                if p + 6 > end || src[p] != 92 || src[p + 1] != 117 {
                    out_next[0] = p
                    return 5
                }
                let u2 = json_parse_hex4(src, p + 2, end)
                if u2 < 56320 || u2 > 57343 {
                    out_next[0] = p
                    return 5
                }
                p += 6
                cp = 65536 + ((u1 - 55296) << 10) + (u2 - 56320)
            } else if u1 >= 56320 && u1 <= 57343 {
                out_next[0] = p
                return 5
            }
            let nw = json_encode_utf8(cp, dst, d, dst_cap)
            if nw < 0 {
                out_next[0] = p
                return 8
            }
            d += nw
        } else {
            out_next[0] = p - 1
            return 5
        }
    }
    out_next[0] = p
    return 4
}

fn json_pow10(exp_abs: int) -> float {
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

// Parses an RFC 8259 number starting at p0 (single-pass mantissa + exponent).
// Outputs into out_num:
//   out_num[0] = end index after number
//   out_num[1] = kind (4 = int, 5 = float)
//   out_num[2] = parsed i64 (when kind == 4)
//   out_f[0]   = parsed f64 (always populated!)
// Returns 0 on success or 3 (json_err_number) on malformed number.
fn json_parse_num(src: u8_buf, p0: int, end: int, mut out_num: i64_buf, mut out_f: f64_buf) -> int {
    mut p = p0
    if p >= end { out_num[0] = p; return 3 }

    mut neg = 0
    if src[p] == 45 {
        neg = 1
        p += 1
        if p >= end { out_num[0] = p; return 3 }
    }

    let c0 = src[p]
    if c0 < 48 || c0 > 57 {
        out_num[0] = p
        return 3
    }

    mut ival = 0
    mut overflow = 0
    mut mant = 0
    mut digits = 0
    mut exp10 = 0
    mut leading = 1
    if c0 == 48 {
        p += 1
        if p < end {
            let nxt = src[p]
            if nxt >= 48 && nxt <= 57 {
                out_num[0] = p
                return 3
            }
        }
    } else {
        leading = 0
        while p < end {
            let d = src[p] - 48
            if d < 0 || d > 9 { break }
            if overflow == 0 {
                // Max signed int is 9223372036854775807; negative allows ...808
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
            if digits < 18 {
                mant = mant * 10 + d
                digits += 1
            } else {
                exp10 += 1
            }
            p += 1
        }
    }

    mut is_float = 0
    if p < end && src[p] == 46 {
        is_float = 1
        p += 1
        if p >= end || src[p] < 48 || src[p] > 57 {
            out_num[0] = p
            return 3
        }
        while p < end {
            let d = src[p] - 48
            if d < 0 || d > 9 { break }
            if leading != 0 && d == 0 {
                exp10 -= 1
            } else {
                leading = 0
                if digits < 18 {
                    mant = mant * 10 + d
                    digits += 1
                    exp10 -= 1
                }
            }
            p += 1
        }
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
            out_num[0] = p
            return 3
        }
        while p < end && src[p] >= 48 && src[p] <= 57 {
            if exp_val < 1000000 {
                exp_val = exp_val * 10 + (src[p] - 48)
            }
            p += 1
        }
    }

    if is_float == 0 && overflow == 0 {
        mut final_i = ival
        if neg != 0 && final_i > 0 {
            final_i = 0 - final_i
        }
        out_num[0] = p
        out_num[1] = 4
        out_num[2] = final_i
        out_f[0] = float(final_i)
        return 0
    }

    if exp_neg != 0 {
        exp10 -= exp_val
    } else {
        exp10 += exp_val
    }

    mut fv = float(mant)
    if mant == 0 {
        fv = 0.0
    } else if exp10 > 0 {
        if exp10 > 308 {
            out_num[0] = p
            return 3
        }
        fv = fv * json_pow10(exp10)
        // Out of range is an error however it is spelled: 1e309 or 1000e306.
        // Infinity could not be written back as JSON.
        if fv - fv != 0.0 {
            out_num[0] = p
            return 3
        }
    } else if exp10 < 0 {
        let en = 0 - exp10
        // The mantissa has up to 18 digits: 324 + 18
        if en > 342 {
            fv = 0.0
        } else if en > 308 {
            fv = fv / json_pow10(308) / json_pow10(en - 308)
        } else {
            fv = fv / json_pow10(en)
        }
    }
    if neg != 0 { fv = 0.0 - fv }

    out_num[0] = p
    out_num[1] = 5
    out_num[2] = 0
    out_f[0] = fv
    return 0
}

