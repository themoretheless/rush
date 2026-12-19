// ---------------------------------------------------------------------------
// 8. Precompiled Zero-Alloc `TimePattern` Engine (LDML/C#/Java + `strftime`)
// ---------------------------------------------------------------------------
//
// Opcodes stored in `ops` (pairs [opcode, arg]):
//   1=LIT((lit_off<<16)+lit_len), 2=YYYY, 3=YY, 4=MM, 5=M, 6=MMM, 7=MMMM,
//   8=DD, 9=D, 10=D_SPACE, 11=DDD, 12=DDDD, 13=HH, 14=H, 15=HH12, 16=H12,
//   17=MIN2, 18=MIN1, 19=SS, 20=S, 21=FRAC(digits), 22=FRAC_TRIM(digits),
//   23=AMPM, 24=TZ_ISO(Z/K), 25=TZ_COLON(zzz), 26=TZ_NOCOLON(zzzz),
//   27=TZ_HH(zz), 28=TZ_ABBR(z/%Z), 29=TZ_IANA(VV)

struct TimePattern {
    ops: i64_buf,
    lits: u8_buf,
    meta: i64_buf
}

fn tm_pat_invalid() -> TimePattern {
    mut ops = i64_buf(2)
    mut lits = u8_buf(1)
    mut meta = i64_buf(4)
    return TimePattern { ops: ops, lits: lits, meta: meta }
}

pub fn time_pattern_is_valid(p: TimePattern) -> int {
    return p.meta[0]
}

fn tm_ascii_lower(ch: int) -> int {
    if ch >= 65 && ch <= 90 { return ch + 32 }
    return ch
}

fn tm_buf_eq_ci(src: u8_buf, off: int, n: int, lit: str) -> int {
    let ln = len(lit)
    if n != ln { return 0 }
    if ln <= 8 {
        mut lb = u8_buf(8)
        u8_write_str(lb, 0, lit)
        mut i = 0
        while i < ln {
            if tm_ascii_lower(src[off + i]) != tm_ascii_lower(lb[i]) { return 0 }
            i += 1
        }
        return 1
    }
    mut lb = u8_buf(ln)
    u8_write_str(lb, 0, lit)
    mut i = 0
    while i < ln {
        if tm_ascii_lower(src[off + i]) != tm_ascii_lower(lb[i]) { return 0 }
        i += 1
    }
    return 1
}

fn tm_month_full_name(m: int) -> str {
    if m == 1 { return "January" }
    if m == 2 { return "February" }
    if m == 3 { return "March" }
    if m == 4 { return "April" }
    if m == 5 { return "May" }
    if m == 6 { return "June" }
    if m == 7 { return "July" }
    if m == 8 { return "August" }
    if m == 9 { return "September" }
    if m == 10 { return "October" }
    if m == 11 { return "November" }
    if m == 12 { return "December" }
    return ""
}

fn tm_dow_full_name(wd: int) -> str {
    if wd == 1 { return "Monday" }
    if wd == 2 { return "Tuesday" }
    if wd == 3 { return "Wednesday" }
    if wd == 4 { return "Thursday" }
    if wd == 5 { return "Friday" }
    if wd == 6 { return "Saturday" }
    if wd == 7 { return "Sunday" }
    return ""
}

fn tm_parse_month_name(src: u8_buf, pos: int, end: int, full: int, mut out_pos: i64_buf) -> int {
    if full == 1 {
        mut m = 1
        while m <= 12 {
            let name = tm_month_full_name(m)
            let nl = len(name)
            if pos + nl <= end && tm_buf_eq_ci(src, pos, nl, name) == 1 {
                out_pos[0] = pos + nl
                return m
            }
            m += 1
        }
        return -1
    }
    if pos + 3 > end { return -1 }
    if tm_buf_eq_ci(src, pos, 3, "Jan") == 1 { out_pos[0] = pos + 3; return 1 }
    if tm_buf_eq_ci(src, pos, 3, "Feb") == 1 { out_pos[0] = pos + 3; return 2 }
    if tm_buf_eq_ci(src, pos, 3, "Mar") == 1 { out_pos[0] = pos + 3; return 3 }
    if tm_buf_eq_ci(src, pos, 3, "Apr") == 1 { out_pos[0] = pos + 3; return 4 }
    if tm_buf_eq_ci(src, pos, 3, "May") == 1 { out_pos[0] = pos + 3; return 5 }
    if tm_buf_eq_ci(src, pos, 3, "Jun") == 1 { out_pos[0] = pos + 3; return 6 }
    if tm_buf_eq_ci(src, pos, 3, "Jul") == 1 { out_pos[0] = pos + 3; return 7 }
    if tm_buf_eq_ci(src, pos, 3, "Aug") == 1 { out_pos[0] = pos + 3; return 8 }
    if tm_buf_eq_ci(src, pos, 3, "Sep") == 1 { out_pos[0] = pos + 3; return 9 }
    if tm_buf_eq_ci(src, pos, 3, "Oct") == 1 { out_pos[0] = pos + 3; return 10 }
    if tm_buf_eq_ci(src, pos, 3, "Nov") == 1 { out_pos[0] = pos + 3; return 11 }
    if tm_buf_eq_ci(src, pos, 3, "Dec") == 1 { out_pos[0] = pos + 3; return 12 }
    return -1
}

fn tm_parse_dow_name(src: u8_buf, pos: int, end: int, full: int, mut out_pos: i64_buf) -> int {
    if full == 1 {
        mut wd = 1
        while wd <= 7 {
            let name = tm_dow_full_name(wd)
            let nl = len(name)
            if pos + nl <= end && tm_buf_eq_ci(src, pos, nl, name) == 1 {
                out_pos[0] = pos + nl
                return wd
            }
            wd += 1
        }
        return -1
    }
    if pos + 3 > end { return -1 }
    if tm_buf_eq_ci(src, pos, 3, "Mon") == 1 { out_pos[0] = pos + 3; return 1 }
    if tm_buf_eq_ci(src, pos, 3, "Tue") == 1 { out_pos[0] = pos + 3; return 2 }
    if tm_buf_eq_ci(src, pos, 3, "Wed") == 1 { out_pos[0] = pos + 3; return 3 }
    if tm_buf_eq_ci(src, pos, 3, "Thu") == 1 { out_pos[0] = pos + 3; return 4 }
    if tm_buf_eq_ci(src, pos, 3, "Fri") == 1 { out_pos[0] = pos + 3; return 5 }
    if tm_buf_eq_ci(src, pos, 3, "Sat") == 1 { out_pos[0] = pos + 3; return 6 }
    if tm_buf_eq_ci(src, pos, 3, "Sun") == 1 { out_pos[0] = pos + 3; return 7 }
    return -1
}

fn tm_parse_uint_range(
    src: u8_buf,
    pos: int,
    end: int,
    min_d: int,
    max_d: int,
    mut out_pair: i64_buf
) -> int {
    mut p = pos
    mut val = 0
    mut cnt = 0
    while p < end && cnt < max_d {
        let d = src[p] - 48
        if d < 0 || d > 9 { break }
        val = val * 10 + d
        cnt += 1
        p += 1
    }
    if cnt < min_d { return -1 }
    out_pair[0] = val
    out_pair[1] = p
    return 0
}

fn tm_parse_tz_named_or_num(
    src: u8_buf,
    pos: int,
    end: int,
    mode: int,
    mut out_pair: i64_buf
) -> int {
    if pos >= end { return -1 }
    let ch = src[pos]
    if ch == 90 || ch == 122 {
        out_pair[0] = 0
        out_pair[1] = pos + 1
        return 0
    }
    if ch == 43 || ch == 45 {
        if pos + 3 > end { return -1 }
        let th = tm_parse_dig2(src, pos + 1)
        if th < 0 || th > 23 { return -1 }
        if mode == 27 {
            mut osec = th * 3600
            if ch == 45 { osec = 0 - osec }
            out_pair[0] = osec
            out_pair[1] = pos + 3
            return 0
        }
        if pos + 6 <= end && src[pos + 3] == 58 {
            let tm = tm_parse_dig2(src, pos + 4)
            if tm < 0 || tm > 59 { return -1 }
            mut osec = (th * 60 + tm) * 60
            if ch == 45 { osec = 0 - osec }
            out_pair[0] = osec
            out_pair[1] = pos + 6
            return 0
        }
        if pos + 5 <= end && src[pos + 3] >= 48 && src[pos + 3] <= 57 {
            let tm = tm_parse_dig2(src, pos + 3)
            if tm < 0 || tm > 59 { return -1 }
            mut osec = (th * 60 + tm) * 60
            if ch == 45 { osec = 0 - osec }
            out_pair[0] = osec
            out_pair[1] = pos + 5
            return 0
        }
        mut osec = th * 3600
        if ch == 45 { osec = 0 - osec }
        out_pair[0] = osec
        out_pair[1] = pos + 3
        return 0
    }
    if mode != 28 { return -1 }
    if pos + 4 <= end {
        if tm_buf_eq_ci(src, pos, 4, "AEDT") == 1 { out_pair[0] = 39600; out_pair[1] = pos + 4; return 0 }
        if tm_buf_eq_ci(src, pos, 4, "AEST") == 1 { out_pair[0] = 36000; out_pair[1] = pos + 4; return 0 }
        if tm_buf_eq_ci(src, pos, 4, "CEST") == 1 { out_pair[0] = 7200; out_pair[1] = pos + 4; return 0 }
    }
    if pos + 3 <= end {
        if tm_buf_eq_ci(src, pos, 3, "UTC") == 1 || tm_buf_eq_ci(src, pos, 3, "GMT") == 1 {
            out_pair[0] = 0; out_pair[1] = pos + 3; return 0
        }
        if tm_buf_eq_ci(src, pos, 3, "EST") == 1 || tm_buf_eq_ci(src, pos, 3, "CDT") == 1 {
            out_pair[0] = -18000; out_pair[1] = pos + 3; return 0
        }
        if tm_buf_eq_ci(src, pos, 3, "EDT") == 1 { out_pair[0] = -14400; out_pair[1] = pos + 3; return 0 }
        if tm_buf_eq_ci(src, pos, 3, "CST") == 1 || tm_buf_eq_ci(src, pos, 3, "MDT") == 1 {
            out_pair[0] = -21600; out_pair[1] = pos + 3; return 0
        }
        if tm_buf_eq_ci(src, pos, 3, "MST") == 1 || tm_buf_eq_ci(src, pos, 3, "PDT") == 1 {
            out_pair[0] = -25200; out_pair[1] = pos + 3; return 0
        }
        if tm_buf_eq_ci(src, pos, 3, "PST") == 1 { out_pair[0] = -28800; out_pair[1] = pos + 3; return 0 }
        if tm_buf_eq_ci(src, pos, 3, "MSK") == 1 { out_pair[0] = 10800; out_pair[1] = pos + 3; return 0 }
        if tm_buf_eq_ci(src, pos, 3, "CET") == 1 || tm_buf_eq_ci(src, pos, 3, "BST") == 1 {
            out_pair[0] = 3600; out_pair[1] = pos + 3; return 0
        }
        if tm_buf_eq_ci(src, pos, 3, "JST") == 1 { out_pair[0] = 32400; out_pair[1] = pos + 3; return 0 }
        if tm_buf_eq_ci(src, pos, 3, "IST") == 1 { out_pair[0] = 19800; out_pair[1] = pos + 3; return 0 }
    }
    if pos + 2 <= end && tm_buf_eq_ci(src, pos, 2, "UT") == 1 {
        out_pair[0] = 0; out_pair[1] = pos + 2; return 0
    }
    return -1
}

fn tm_pat_emit_op(mut ops: i64_buf, mut meta: i64_buf, op: int, arg: int) -> int {
    let cnt = meta[1]
    if cnt >= 128 { return -1 }
    ops[cnt * 2] = op
    ops[cnt * 2 + 1] = arg
    meta[1] = cnt + 1
    return 0
}

fn tm_pat_emit_lit(mut ops: i64_buf, mut lits: u8_buf, mut meta: i64_buf, ch: int) -> int {
    let lpos = meta[2]
    if lpos >= 512 { return -1 }
    lits[lpos] = ch
    meta[2] = lpos + 1
    let cnt = meta[1]
    if cnt > 0 && ops[(cnt - 1) * 2] == 1 {
        let prev = ops[(cnt - 1) * 2 + 1]
        let po = (prev >> 16) & 65535
        let pl = prev & 65535
        if po + pl == lpos {
            ops[(cnt - 1) * 2 + 1] = (po << 16) + (pl + 1)
            return 0
        }
    }
    return tm_pat_emit_op(ops, meta, 1, (lpos << 16) + 1)
}

pub fn time_pattern_compile(pat: str) -> TimePattern {
    let n = len(pat)
    if n == 0 || n > 256 { return tm_pat_invalid() }
    mut pb = u8_buf(260)
    let _w = u8_write_str(pb, 0, pat)
    mut ops = i64_buf(256)
    mut lits = u8_buf(512)
    mut meta = i64_buf(4)

    mut i = 0
    while i < n {
        let ch = pb[i]
        if ch == 39 {
            // Single-quoted literal: '' -> literal ', or 'text' with '' -> '
            i += 1
            if i < n && pb[i] == 39 && (i + 1 >= n || pb[i + 1] != 39) {
                if tm_pat_emit_lit(ops, lits, meta, 39) != 0 { return tm_pat_invalid() }
                i += 1
            } else {
                mut closed = 0
                while i < n {
                    if pb[i] == 39 {
                        if i + 1 < n && pb[i + 1] == 39 {
                            if tm_pat_emit_lit(ops, lits, meta, 39) != 0 { return tm_pat_invalid() }
                            i += 2
                        } else {
                            i += 1
                            closed = 1
                            break
                        }
                    } else {
                        if tm_pat_emit_lit(ops, lits, meta, pb[i]) != 0 { return tm_pat_invalid() }
                        i += 1
                    }
                }
                if closed == 0 { return tm_pat_invalid() }
            }
        } else if ch == 92 {
            // Backslash escape: \x -> literal x
            i += 1
            if i >= n { return tm_pat_invalid() }
            if tm_pat_emit_lit(ops, lits, meta, pb[i]) != 0 { return tm_pat_invalid() }
            i += 1
        } else {
            mut run = 1
            while i + run < n && pb[i + run] == ch { run += 1 }
            mut op = 0
            mut arg = 0
            mut step = run
            if ch == 121 {
                // 'y'
                if run == 2 { op = 3 } else { op = 2; step = 4 }
                if run != 2 && run != 4 { return tm_pat_invalid() }
            } else if ch == 77 {
                // 'M'
                if run == 1 { op = 5 }
                else if run == 2 { op = 4 }
                else if run == 3 { op = 6 }
                else if run == 4 { op = 7 }
                else { return tm_pat_invalid() }
            } else if ch == 100 {
                // 'd'
                if run == 1 { op = 9 }
                else if run == 2 { op = 8 }
                else if run == 3 { op = 11 }
                else if run == 4 { op = 12 }
                else { return tm_pat_invalid() }
            } else if ch == 72 {
                // 'H'
                if run == 1 { op = 14 } else if run == 2 { op = 13 } else { return tm_pat_invalid() }
            } else if ch == 104 {
                // 'h'
                if run == 1 { op = 16 } else if run == 2 { op = 15 } else { return tm_pat_invalid() }
            } else if ch == 109 {
                // 'm'
                if run == 1 { op = 18 } else if run == 2 { op = 17 } else { return tm_pat_invalid() }
            } else if ch == 115 {
                // 's'
                if run == 1 { op = 20 } else if run == 2 { op = 19 } else { return tm_pat_invalid() }
            } else if ch == 102 || ch == 83 {
                // 'f' or 'S'
                if run > 9 { return tm_pat_invalid() }
                op = 21; arg = run
            } else if ch == 70 {
                // 'F'
                if run > 9 { return tm_pat_invalid() }
                op = 22; arg = run
            } else if ch == 116 || ch == 97 {
                // 'tt' or 'a'
                if (ch == 116 && run == 2) || (ch == 97 && run == 1) {
                    op = 23
                } else {
                    return tm_pat_invalid()
                }
            } else if ch == 75 || ch == 90 {
                // 'K' or 'Z'
                if run == 1 { op = 24 } else { return tm_pat_invalid() }
            } else if ch == 122 {
                // 'z'
                if run == 1 { op = 28 }
                else if run == 2 { op = 27 }
                else if run == 3 { op = 25 }
                else if run == 4 { op = 26 }
                else { return tm_pat_invalid() }
            } else if ch == 86 {
                // 'VV'
                if run == 2 { op = 29 } else { return tm_pat_invalid() }
            } else if (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) {
                return tm_pat_invalid()
            } else {
                // Punctuation/delimiter literal (single char)
                step = 1
                if tm_pat_emit_lit(ops, lits, meta, ch) != 0 { return tm_pat_invalid() }
            }
            if op != 0 {
                if tm_pat_emit_op(ops, meta, op, arg) != 0 { return tm_pat_invalid() }
            }
            i += step
        }
    }
    meta[0] = 1
    return TimePattern { ops: ops, lits: lits, meta: meta }
}

pub fn time_pattern_compile_strftime(pat: str) -> TimePattern {
    let n = len(pat)
    if n == 0 || n > 256 { return tm_pat_invalid() }
    mut pb = u8_buf(260)
    let _w = u8_write_str(pb, 0, pat)
    mut ops = i64_buf(256)
    mut lits = u8_buf(512)
    mut meta = i64_buf(4)

    mut i = 0
    while i < n {
        let ch = pb[i]
        if ch != 37 {
            if tm_pat_emit_lit(ops, lits, meta, ch) != 0 { return tm_pat_invalid() }
            i += 1
        } else {
            i += 1
            if i >= n { return tm_pat_invalid() }
            let spec = pb[i]
            mut rc = 0
            if spec == 37 { rc = tm_pat_emit_lit(ops, lits, meta, 37) }
            else if spec == 89 { rc = tm_pat_emit_op(ops, meta, 2, 0) }   // %Y
            else if spec == 121 { rc = tm_pat_emit_op(ops, meta, 3, 0) }  // %y
            else if spec == 109 { rc = tm_pat_emit_op(ops, meta, 4, 0) }  // %m
            else if spec == 98 || spec == 104 { rc = tm_pat_emit_op(ops, meta, 6, 0) } // %b/%h
            else if spec == 66 { rc = tm_pat_emit_op(ops, meta, 7, 0) }   // %B
            else if spec == 100 { rc = tm_pat_emit_op(ops, meta, 8, 0) }  // %d
            else if spec == 101 { rc = tm_pat_emit_op(ops, meta, 10, 0) } // %e
            else if spec == 97 { rc = tm_pat_emit_op(ops, meta, 11, 0) }  // %a
            else if spec == 65 { rc = tm_pat_emit_op(ops, meta, 12, 0) }  // %A
            else if spec == 72 { rc = tm_pat_emit_op(ops, meta, 13, 0) }  // %H
            else if spec == 73 { rc = tm_pat_emit_op(ops, meta, 15, 0) }  // %I
            else if spec == 77 { rc = tm_pat_emit_op(ops, meta, 17, 0) }  // %M
            else if spec == 83 { rc = tm_pat_emit_op(ops, meta, 19, 0) }  // %S
            else if spec == 102 { rc = tm_pat_emit_op(ops, meta, 21, 6) } // %f
            else if spec == 112 { rc = tm_pat_emit_op(ops, meta, 23, 0) } // %p
            else if spec == 122 { rc = tm_pat_emit_op(ops, meta, 26, 0) } // %z
            else if spec == 90 { rc = tm_pat_emit_op(ops, meta, 28, 0) }  // %Z
            else if spec == 70 {
                // %F = %Y-%m-%d
                rc = tm_pat_emit_op(ops, meta, 2, 0)
                if rc == 0 { rc = tm_pat_emit_lit(ops, lits, meta, 45) }
                if rc == 0 { rc = tm_pat_emit_op(ops, meta, 4, 0) }
                if rc == 0 { rc = tm_pat_emit_lit(ops, lits, meta, 45) }
                if rc == 0 { rc = tm_pat_emit_op(ops, meta, 8, 0) }
            } else if spec == 84 {
                // %T = %H:%M:%S
                rc = tm_pat_emit_op(ops, meta, 13, 0)
                if rc == 0 { rc = tm_pat_emit_lit(ops, lits, meta, 58) }
                if rc == 0 { rc = tm_pat_emit_op(ops, meta, 17, 0) }
                if rc == 0 { rc = tm_pat_emit_lit(ops, lits, meta, 58) }
                if rc == 0 { rc = tm_pat_emit_op(ops, meta, 19, 0) }
            } else if spec == 82 {
                // %R = %H:%M
                rc = tm_pat_emit_op(ops, meta, 13, 0)
                if rc == 0 { rc = tm_pat_emit_lit(ops, lits, meta, 58) }
                if rc == 0 { rc = tm_pat_emit_op(ops, meta, 17, 0) }
            } else if spec == 68 {
                // %D = %m/%d/%y
                rc = tm_pat_emit_op(ops, meta, 4, 0)
                if rc == 0 { rc = tm_pat_emit_lit(ops, lits, meta, 47) }
                if rc == 0 { rc = tm_pat_emit_op(ops, meta, 8, 0) }
                if rc == 0 { rc = tm_pat_emit_lit(ops, lits, meta, 47) }
                if rc == 0 { rc = tm_pat_emit_op(ops, meta, 3, 0) }
            } else if spec == 58 && i + 1 < n && pb[i + 1] == 122 {
                // %:z
                rc = tm_pat_emit_op(ops, meta, 25, 0)
                i += 1
            } else if (spec == 51 || spec == 54 || spec == 57) && i + 1 < n && pb[i + 1] == 102 {
                // %3f / %6f / %9f
                rc = tm_pat_emit_op(ops, meta, 21, spec - 48)
                i += 1
            } else {
                return tm_pat_invalid()
            }
            if rc != 0 { return tm_pat_invalid() }
            i += 1
        }
    }
    meta[0] = 1
    return TimePattern { ops: ops, lits: lits, meta: meta }
}

fn tm_fmt_u2_or_u1(lut: i64_buf, val: int, pad: int, mut dst: u8_buf, p: int) -> int {
    if pad == 1 || val >= 10 {
        if val < 100 {
            u8_put_le(dst, p, 2, lut[val])
            return p + 2
        }
        return p + u8_write_int(dst, p, val)
    }
    dst[p] = 48 + val
    return p + 1
}

fn tm_fmt_frac_digits(ns: int, w: int, trim: int, mut dst: u8_buf, p: int) -> int {
    mut end_w = w
    if end_w > 9 { end_w = 9 }
    mut div = 100000000
    if trim == 1 {
        mut rem_scale = 1
        mut k = 0
        while k < 9 - end_w {
            rem_scale *= 10
            k += 1
        }
        mut val = ns / rem_scale
        mut check = val
        mut len_nz = end_w
        while len_nz > 0 && (check % 10) == 0 {
            check = check / 10
            len_nz -= 1
        }
        end_w = len_nz
    }
    mut rem = ns
    mut i = 0
    mut pos = p
    while i < end_w {
        let dig = rem / div
        dst[pos] = 48 + dig
        rem -= dig * div
        pos += 1
        div = div / 10
        i += 1
    }
    return pos
}

fn tm_fmt_tz_off_into(lut: i64_buf, osec_in: int, mode: int, mut dst: u8_buf, p: int) -> int {
    if mode == 24 && osec_in == 0 {
        dst[p] = 90
        return p + 1
    }
    mut osec = osec_in
    mut pos = p
    if osec < 0 {
        dst[pos] = 45
        osec = 0 - osec
    } else {
        dst[pos] = 43
    }
    pos += 1
    let omin = osec / 60
    u8_put_le(dst, pos, 2, lut[(omin / 60) % 100])
    pos += 2
    if mode == 27 { return pos }
    if mode == 24 || mode == 25 {
        dst[pos] = 58
        pos += 1
    }
    u8_put_le(dst, pos, 2, lut[omin % 60])
    return pos + 2
}

fn tm_fmt_compiled_no_tz(c: TimeCodec, dt: DateTime, pat: TimePattern, mut dst: u8_buf, off: int) -> int {
    if pat.meta[0] != 1 { return -1 }
    let local_s = dt.unix_secs + dt.offset_sec
    let days = tm_floor_div(local_s, 86400)
    let sod = tm_floor_mod(local_s, 86400)
    let packed = tm_civil_pack(days)
    let y = packed >> 16
    let m = (packed >> 8) & 255
    let d = packed & 255
    let hh = sod / 3600
    let mm = (sod / 60) % 60
    let ss = sod % 60
    let ns = dt.nsec
    let osec = dt.offset_sec
    let wd = tm_floor_mod(days + 3, 7) + 1
    mut h12 = hh % 12
    if h12 == 0 { h12 = 12 }

    let lut = c.d2_lut16
    let cnt = pat.meta[1]
    mut p = off
    mut i = 0
    while i < cnt {
        let op = pat.ops[i * 2]
        let arg = pat.ops[i * 2 + 1]
        if op == 1 {
            let lo = (arg >> 16) & 65535
            let ll = arg & 65535
            buf_copy(dst, p, pat.lits, lo, ll)
            p += ll
        } else if op == 2 {
            p = tm_fmt_year(lut, y, dst, p)
        } else if op == 3 {
            u8_put_le(dst, p, 2, lut[tm_floor_mod(y, 100)])
            p += 2
        } else if op == 4 || op == 5 {
            p = tm_fmt_u2_or_u1(lut, m, op == 4, dst, p)
        } else if op == 6 {
            buf_copy(dst, p, c.mon3, (m - 1) * 3, 3)
            p += 3
        } else if op == 7 {
            p += u8_write_str(dst, p, tm_month_full_name(m))
        } else if op == 8 || op == 9 {
            p = tm_fmt_u2_or_u1(lut, d, op == 8, dst, p)
        } else if op == 10 {
            if d < 10 {
                dst[p] = 32; dst[p + 1] = 48 + d; p += 2
            } else {
                u8_put_le(dst, p, 2, lut[d]); p += 2
            }
        } else if op == 11 {
            buf_copy(dst, p, c.dow3, (wd - 1) * 3, 3)
            p += 3
        } else if op == 12 {
            p += u8_write_str(dst, p, tm_dow_full_name(wd))
        } else if op == 13 || op == 14 {
            p = tm_fmt_u2_or_u1(lut, hh, op == 13, dst, p)
        } else if op == 15 || op == 16 {
            p = tm_fmt_u2_or_u1(lut, h12, op == 15, dst, p)
        } else if op == 17 || op == 18 {
            p = tm_fmt_u2_or_u1(lut, mm, op == 17, dst, p)
        } else if op == 19 || op == 20 {
            p = tm_fmt_u2_or_u1(lut, ss, op == 19, dst, p)
        } else if op == 21 {
            p = tm_fmt_frac_digits(ns, arg, 0, dst, p)
        } else if op == 22 {
            p = tm_fmt_frac_digits(ns, arg, 1, dst, p)
        } else if op == 23 {
            if hh < 12 { p += u8_write_str(dst, p, "AM") }
            else { p += u8_write_str(dst, p, "PM") }
        } else if op == 24 || op == 25 || op == 26 || op == 27 {
            p = tm_fmt_tz_off_into(lut, osec, op, dst, p)
        } else if op == 28 || op == 29 {
            if osec == 0 {
                p += u8_write_str(dst, p, "UTC")
            } else {
                p = tm_fmt_tz_off_into(lut, osec, 25, dst, p)
            }
        }
        i += 1
    }
    return p - off
}

fn tm_fmt_compiled_core(
    c: TimeCodec,
    dt: DateTime,
    pat: TimePattern,
    has_tz: int,
    tz: TimeZone,
    mut dst: u8_buf,
    off: int
) -> int {
    if has_tz != 1 { return tm_fmt_compiled_no_tz(c, dt, pat, dst, off) }
    if pat.meta[0] != 1 { return -1 }
    let use_dt = dt_in_tz(dt, tz)
    let local_s = use_dt.unix_secs + use_dt.offset_sec
    let days = tm_floor_div(local_s, 86400)
    let sod = tm_floor_mod(local_s, 86400)
    let packed = tm_civil_pack(days)
    let y = packed >> 16
    let m = (packed >> 8) & 255
    let d = packed & 255
    let hh = sod / 3600
    let mm = (sod / 60) % 60
    let ss = sod % 60
    let ns = use_dt.nsec
    let osec = use_dt.offset_sec
    let wd = tm_floor_mod(days + 3, 7) + 1
    mut h12 = hh % 12
    if h12 == 0 { h12 = 12 }

    let lut = c.d2_lut16
    let cnt = pat.meta[1]
    mut p = off
    mut i = 0
    while i < cnt {
        let op = pat.ops[i * 2]
        let arg = pat.ops[i * 2 + 1]
        if op == 1 {
            let lo = (arg >> 16) & 65535
            let ll = arg & 65535
            buf_copy(dst, p, pat.lits, lo, ll)
            p += ll
        } else if op == 2 {
            p = tm_fmt_year(lut, y, dst, p)
        } else if op == 3 {
            u8_put_le(dst, p, 2, lut[tm_floor_mod(y, 100)])
            p += 2
        } else if op == 4 || op == 5 {
            p = tm_fmt_u2_or_u1(lut, m, op == 4, dst, p)
        } else if op == 6 {
            buf_copy(dst, p, c.mon3, (m - 1) * 3, 3)
            p += 3
        } else if op == 7 {
            p += u8_write_str(dst, p, tm_month_full_name(m))
        } else if op == 8 || op == 9 {
            p = tm_fmt_u2_or_u1(lut, d, op == 8, dst, p)
        } else if op == 10 {
            if d < 10 {
                dst[p] = 32; dst[p + 1] = 48 + d; p += 2
            } else {
                u8_put_le(dst, p, 2, lut[d]); p += 2
            }
        } else if op == 11 {
            buf_copy(dst, p, c.dow3, (wd - 1) * 3, 3)
            p += 3
        } else if op == 12 {
            p += u8_write_str(dst, p, tm_dow_full_name(wd))
        } else if op == 13 || op == 14 {
            p = tm_fmt_u2_or_u1(lut, hh, op == 13, dst, p)
        } else if op == 15 || op == 16 {
            p = tm_fmt_u2_or_u1(lut, h12, op == 15, dst, p)
        } else if op == 17 || op == 18 {
            p = tm_fmt_u2_or_u1(lut, mm, op == 17, dst, p)
        } else if op == 19 || op == 20 {
            p = tm_fmt_u2_or_u1(lut, ss, op == 19, dst, p)
        } else if op == 21 {
            p = tm_fmt_frac_digits(ns, arg, 0, dst, p)
        } else if op == 22 {
            p = tm_fmt_frac_digits(ns, arg, 1, dst, p)
        } else if op == 23 {
            if hh < 12 { p += u8_write_str(dst, p, "AM") }
            else { p += u8_write_str(dst, p, "PM") }
        } else if op == 24 || op == 25 || op == 26 || op == 27 {
            p = tm_fmt_tz_off_into(lut, osec, op, dst, p)
        } else if op == 28 {
            p += tz_abbr_copy_at(tz, dt.unix_secs, dst, p)
        } else if op == 29 {
            p += u8_write_str(dst, p, tz.name)
        }
        i += 1
    }
    return p - off
}

pub fn dt_fmt_compiled(c: TimeCodec, dt: DateTime, pat: TimePattern, mut dst: u8_buf, off: int) -> int {
    return tm_fmt_compiled_no_tz(c, dt, pat, dst, off)
}

pub fn dt_fmt_compiled_tz(
    c: TimeCodec,
    dt: DateTime,
    tz: TimeZone,
    pat: TimePattern,
    mut dst: u8_buf,
    off: int
) -> int {
    return tm_fmt_compiled_core(c, dt, pat, 1, tz, dst, off)
}

pub fn dt_fmt_pattern(c: TimeCodec, dt: DateTime, pat: str, mut dst: u8_buf, off: int) -> int {
    let cp = time_pattern_compile(pat)
    return tm_fmt_compiled_no_tz(c, dt, cp, dst, off)
}

fn tm_pat_buf_cap(cp: TimePattern, tz_name_len: int) -> int {
    mut nops = len(cp.ops) / 2
    if nops < 0 { nops = 0 }
    mut cap = 256 + nops * 16 + tz_name_len * 2 + len(cp.lits)
    if cap > 65536 { cap = 65536 }
    return cap
}

pub fn dt_to_pattern_str(c: TimeCodec, dt: DateTime, pat: str) -> str {
    let cp = time_pattern_compile(pat)
    mut b = u8_buf(tm_pat_buf_cap(cp, 0))
    let n = tm_fmt_compiled_no_tz(c, dt, cp, b, 0)
    if n < 0 { return "" }
    return str_from_u8(b, 0, n)
}

pub fn dt_to_pattern_tz_str(c: TimeCodec, dt: DateTime, tz: TimeZone, pat: str) -> str {
    let cp = time_pattern_compile(pat)
    mut b = u8_buf(tm_pat_buf_cap(cp, len(tz.name)))
    let n = tm_fmt_compiled_core(c, dt, cp, 1, tz, b, 0)
    if n < 0 { return "" }
    return str_from_u8(b, 0, n)
}

pub fn dt_fmt_strftime(c: TimeCodec, dt: DateTime, pat: str, mut dst: u8_buf, off: int) -> int {
    let cp = time_pattern_compile_strftime(pat)
    return tm_fmt_compiled_no_tz(c, dt, cp, dst, off)
}

pub fn dt_to_strftime_str(c: TimeCodec, dt: DateTime, pat: str) -> str {
    let cp = time_pattern_compile_strftime(pat)
    mut b = u8_buf(tm_pat_buf_cap(cp, 0))
    let n = tm_fmt_compiled_no_tz(c, dt, cp, b, 0)
    if n < 0 { return "" }
    return str_from_u8(b, 0, n)
}

pub fn date_fmt_pattern(c: TimeCodec, d: DateOnly, pat: str, mut dst: u8_buf, off: int) -> int {
    return dt_fmt_pattern(c, dt_from_date_time(d, TimeOnly { ns_of_day: 0 }, 0), pat, dst, off)
}

pub fn date_to_pattern_str(c: TimeCodec, d: DateOnly, pat: str) -> str {
    return dt_to_pattern_str(c, dt_from_date_time(d, TimeOnly { ns_of_day: 0 }, 0), pat)
}

pub fn time_fmt_pattern(c: TimeCodec, t: TimeOnly, pat: str, mut dst: u8_buf, off: int) -> int {
    return dt_fmt_pattern(c, dt_from_date_time(DateOnly { days: 0 }, t, 0), pat, dst, off)
}

pub fn time_to_pattern_str(c: TimeCodec, t: TimeOnly, pat: str) -> str {
    return dt_to_pattern_str(c, dt_from_date_time(DateOnly { days: 0 }, t, 0), pat)
}

pub fn dt_parse_compiled(
    src: u8_buf,
    off: int,
    n: int,
    pat: TimePattern,
    mut out_triple: i64_buf
) -> int {
    if pat.meta[0] != 1 { return -1 }
    // st: [0]=y(1970), [1]=m(1), [2]=d(1), [3]=hh(0), [4]=mm(0), [5]=ss(0),
    //     [6]=ns(0), [7]=offset(0), [8]=has_h12(0), [9]=h12(0), [10]=ampm(-1)
    mut st = i64_buf(12)
    st[0] = 1970
    st[1] = 1
    st[2] = 1
    st[10] = -1

    mut pr = i64_buf(4)
    mut p = off
    let end = off + n
    let cnt = pat.meta[1]
    mut i = 0
    while i < cnt {
        let op = pat.ops[i * 2]
        let arg = pat.ops[i * 2 + 1]
        if op == 1 {
            let lo = (arg >> 16) & 65535
            let ll = arg & 65535
            if p + ll > end { return -2 }
            mut k = 0
            while k < ll {
                if src[p + k] != pat.lits[lo + k] { return -2 }
                k += 1
            }
            p += ll
        } else if op == 2 {
            if tm_parse_uint_range(src, p, end, 4, 4, pr) != 0 { return -3 }
            st[0] = pr[0]; p = pr[1]
        } else if op == 3 {
            if tm_parse_uint_range(src, p, end, 2, 2, pr) != 0 { return -3 }
            mut yy = pr[0]
            if yy >= 70 { st[0] = 1900 + yy } else { st[0] = 2000 + yy }
            p = pr[1]
        } else if op == 4 || op == 5 {
            mut md = 1
            if op == 4 { md = 2 }
            if tm_parse_uint_range(src, p, end, md, 2, pr) != 0 { return -3 }
            st[1] = pr[0]; p = pr[1]
        } else if op == 6 || op == 7 {
            let mv = tm_parse_month_name(src, p, end, op == 7, pr)
            if mv < 0 { return -3 }
            st[1] = mv; p = pr[0]
        } else if op == 8 || op == 9 {
            mut md = 1
            if op == 8 { md = 2 }
            if tm_parse_uint_range(src, p, end, md, 2, pr) != 0 { return -3 }
            st[2] = pr[0]; p = pr[1]
        } else if op == 10 {
            if p < end && src[p] == 32 {
                p += 1
                if tm_parse_uint_range(src, p, end, 1, 1, pr) != 0 { return -3 }
                st[2] = pr[0]; p = pr[1]
            } else {
                if tm_parse_uint_range(src, p, end, 1, 2, pr) != 0 { return -3 }
                st[2] = pr[0]; p = pr[1]
            }
        } else if op == 11 || op == 12 {
            let wv = tm_parse_dow_name(src, p, end, op == 12, pr)
            if wv < 0 { return -3 }
            p = pr[0]
        } else if op == 13 || op == 14 {
            mut md = 1
            if op == 13 { md = 2 }
            if tm_parse_uint_range(src, p, end, md, 2, pr) != 0 { return -3 }
            st[3] = pr[0]; p = pr[1]
        } else if op == 15 || op == 16 {
            mut md = 1
            if op == 15 { md = 2 }
            if tm_parse_uint_range(src, p, end, md, 2, pr) != 0 { return -3 }
            st[8] = 1; st[9] = pr[0]; p = pr[1]
        } else if op == 17 || op == 18 {
            mut md = 1
            if op == 17 { md = 2 }
            if tm_parse_uint_range(src, p, end, md, 2, pr) != 0 { return -3 }
            st[4] = pr[0]; p = pr[1]
        } else if op == 19 || op == 20 {
            mut md = 1
            if op == 19 { md = 2 }
            if tm_parse_uint_range(src, p, end, md, 2, pr) != 0 { return -3 }
            st[5] = pr[0]; p = pr[1]
        } else if op == 21 || op == 22 {
            mut scale = 100000000
            mut cnt_f = 0
            mut ns_v = 0
            while p < end && cnt_f < arg {
                let d = src[p] - 48
                if d < 0 || d > 9 { break }
                ns_v += d * scale
                scale = scale / 10
                cnt_f += 1
                p += 1
            }
            if op == 21 && cnt_f != arg { return -3 }
            st[6] = ns_v
        } else if op == 23 {
            if p + 2 > end { return -3 }
            if tm_buf_eq_ci(src, p, 2, "AM") == 1 { st[10] = 0; p += 2 }
            else if tm_buf_eq_ci(src, p, 2, "PM") == 1 { st[10] = 1; p += 2 }
            else { return -3 }
        } else if op >= 24 && op <= 28 {
            if tm_parse_tz_named_or_num(src, p, end, op, pr) != 0 { return -3 }
            st[7] = pr[0]; p = pr[1]
        } else if op == 29 {
            let zstart = p
            while p < end {
                let zc = src[p]
                let is_ok = tm_is_ascii_alpha(zc) == 1 || (zc >= 48 && zc <= 57) || zc == 47 || zc == 95 || zc == 43 || zc == 45
                if is_ok == 0 { break }
                p += 1
            }
            if p == zstart { return -3 }
        }
        i += 1
    }
    if p != end { return -4 }

    mut hh = st[3]
    if st[8] == 1 {
        let h12 = st[9]
        if h12 < 1 || h12 > 12 { return -5 }
        if st[10] == 1 {
            if h12 == 12 { hh = 12 } else { hh = h12 + 12 }
        } else if st[10] == 0 {
            if h12 == 12 { hh = 0 } else { hh = h12 }
        } else {
            hh = h12
        }
    }
    let y = st[0]
    let m = st[1]
    let d = st[2]
    let dim = date_days_in_month(y, m)
    if dim <= 0 || d < 1 || d > dim { return -5 }
    if hh < 0 || hh > 23 || st[4] < 0 || st[4] > 59 || st[5] < 0 || st[5] > 59 { return -5 }

    let days = tm_days_from_civil(y, m, d)
    let local_s = days * 86400 + hh * 3600 + st[4] * 60 + st[5]
    out_triple[0] = local_s - st[7]
    out_triple[1] = st[6]
    out_triple[2] = st[7]
    return 0
}

pub fn dt_parse_pattern(src: u8_buf, off: int, n: int, pat: str, mut out_triple: i64_buf) -> int {
    return dt_parse_compiled(src, off, n, time_pattern_compile(pat), out_triple)
}

pub fn dt_parse_pattern_str(s: str, pat: str, mut out_triple: i64_buf) -> int {
    let n = len(s)
    if n <= 0 || n > 256 { return -1 }
    mut b = u8_buf(256)
    let _w = u8_write_str(b, 0, s)
    return dt_parse_pattern(b, 0, n, pat, out_triple)
}

pub fn dt_parse_strftime(src: u8_buf, off: int, n: int, pat: str, mut out_triple: i64_buf) -> int {
    return dt_parse_compiled(src, off, n, time_pattern_compile_strftime(pat), out_triple)
}

pub fn dt_parse_strftime_str(s: str, pat: str, mut out_triple: i64_buf) -> int {
    let n = len(s)
    if n <= 0 || n > 256 { return -1 }
    mut b = u8_buf(256)
    let _w = u8_write_str(b, 0, s)
    return dt_parse_strftime(b, 0, n, pat, out_triple)
}

pub fn date_parse_pattern(src: u8_buf, off: int, n: int, pat: str, mut out_days: i64_buf) -> int {
    mut tri = i64_buf(4)
    let rc = dt_parse_pattern(src, off, n, pat, tri)
    if rc != 0 { return rc }
    out_days[0] = tm_floor_div(tri[0] + tri[2], 86400)
    return 0
}

pub fn date_parse_pattern_str(s: str, pat: str, mut out_days: i64_buf) -> int {
    let n = len(s)
    if n <= 0 || n > 256 { return -1 }
    mut b = u8_buf(256)
    let _w = u8_write_str(b, 0, s)
    return date_parse_pattern(b, 0, n, pat, out_days)
}

pub fn time_parse_pattern(src: u8_buf, off: int, n: int, pat: str, mut out_ns: i64_buf) -> int {
    mut tri = i64_buf(4)
    let rc = dt_parse_pattern(src, off, n, pat, tri)
    if rc != 0 { return rc }
    let sod = tm_floor_mod(tri[0] + tri[2], 86400)
    out_ns[0] = sod * 1000000000 + tri[1]
    return 0
}

pub fn time_parse_pattern_str(s: str, pat: str, mut out_ns: i64_buf) -> int {
    let n = len(s)
    if n <= 0 || n > 256 { return -1 }
    mut b = u8_buf(256)
    let _w = u8_write_str(b, 0, s)
    return time_parse_pattern(b, 0, n, pat, out_ns)
}

