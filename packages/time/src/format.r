// ---------------------------------------------------------------------------
// 5. Zero-Alloc 16-Bit LUT Formatting (`TimeCodec`: RFC 3339 & RFC 9110 HTTP-date)
// ---------------------------------------------------------------------------

struct TimeCodec {
    d2_lut16: i64_buf,
    dow3: u8_buf,
    mon3: u8_buf
}

pub fn time_codec_new() -> TimeCodec {
    mut lut = i64_buf(100)
    mut i = 0
    while i < 100 {
        let d0 = 48 + i / 10
        let d1 = 48 + (i % 10)
        lut[i] = d0 + (d1 << 8)
        i += 1
    }
    mut dow = u8_buf(24)
    let _w1 = u8_write_str(dow, 0, "MonTueWedThuFriSatSun")
    mut mon = u8_buf(40)
    let _w2 = u8_write_str(mon, 0, "JanFebMarAprMayJunJulAugSepOctNovDec")
    return TimeCodec {
        d2_lut16: lut,
        dow3: dow,
        mon3: mon
    }
}

fn tm_fmt_year(lut: i64_buf, y: int, mut dst: u8_buf, off: int) -> int {
    mut p = off
    mut yr = y
    if yr < 0 {
        dst[p] = 45
        p += 1
        yr = 0 - yr
    }
    if yr <= 9999 {
        u8_put_le(dst, p, 2, lut[yr / 100])
        u8_put_le(dst, p + 2, 2, lut[yr % 100])
        return p + 4
    }
    return p + u8_write_int(dst, p, yr)
}

fn tm_fmt_ymd_parts(lut: i64_buf, y: int, m: int, d: int, mut dst: u8_buf, off: int) -> int {
    mut p = tm_fmt_year(lut, y, dst, off)
    dst[p] = 45
    u8_put_le(dst, p + 1, 2, lut[m])
    dst[p + 3] = 45
    u8_put_le(dst, p + 4, 2, lut[d])
    return p + 6
}

fn tm_fmt_hms_parts(
    lut: i64_buf,
    hh: int,
    mm: int,
    ss: int,
    ns: int,
    frac_digits: int,
    mut dst: u8_buf,
    off: int
) -> int {
    u8_put_le(dst, off, 2, lut[hh])
    dst[off + 2] = 58
    u8_put_le(dst, off + 3, 2, lut[mm])
    dst[off + 5] = 58
    u8_put_le(dst, off + 6, 2, lut[ss])
    mut p = off + 8
    if frac_digits <= 0 { return p }
    dst[p] = 46
    p += 1
    mut digits = frac_digits
    if digits > 9 { digits = 9 }
    mut rem = ns
    mut div = 100000000
    mut i = 0
    while i < digits {
        let dig = rem / div
        dst[p + i] = 48 + dig
        rem -= dig * div
        div = div / 10
        i += 1
    }
    return p + digits
}

pub fn date_fmt_iso(c: TimeCodec, d: DateOnly, mut dst: u8_buf, off: int) -> int {
    let packed = tm_civil_pack(d.days)
    let end_p = tm_fmt_ymd_parts(c.d2_lut16, packed >> 16, (packed >> 8) & 255, packed & 255, dst, off)
    return end_p - off
}

pub fn time_fmt_iso(c: TimeCodec, t: TimeOnly, frac_digits: int, mut dst: u8_buf, off: int) -> int {
    let hh = t.ns_of_day / 3600000000000
    let mm = (t.ns_of_day / 60000000000) % 60
    let ss = (t.ns_of_day / 1000000000) % 60
    let ns = t.ns_of_day % 1000000000
    let end_p = tm_fmt_hms_parts(c.d2_lut16, hh, mm, ss, ns, frac_digits, dst, off)
    return end_p - off
}

pub fn dt_fmt_rfc3339(c: TimeCodec, dt: DateTime, frac_digits: int, mut dst: u8_buf, off: int) -> int {
    let local_s = dt.unix_secs + dt.offset_sec
    let days = tm_floor_div(local_s, 86400)
    let sod = tm_floor_mod(local_s, 86400)
    let packed = tm_civil_pack(days)

    let lut = c.d2_lut16
    mut p = tm_fmt_ymd_parts(lut, packed >> 16, (packed >> 8) & 255, packed & 255, dst, off)
    dst[p] = 84 // 'T'
    p += 1
    p = tm_fmt_hms_parts(lut, sod / 3600, (sod / 60) % 60, sod % 60, dt.nsec, frac_digits, dst, p)

    if dt.offset_sec == 0 {
        dst[p] = 90 // 'Z'
        return p + 1 - off
    }
    mut osec = dt.offset_sec
    if osec < 0 {
        dst[p] = 45 // '-'
        osec = 0 - osec
    } else {
        dst[p] = 43 // '+'
    }
    let omin = osec / 60
    u8_put_le(dst, p + 1, 2, lut[(omin / 60) % 100])
    dst[p + 3] = 58
    u8_put_le(dst, p + 4, 2, lut[omin % 60])
    return p + 6 - off
}

// Formats UTC instant as exact 29-byte RFC 9110 IMF-fixdate: "Thu, 17 Dec 2026 10:24:43 GMT".
pub fn dt_fmt_http_date(c: TimeCodec, dt: DateTime, mut dst: u8_buf, off: int) -> int {
    let days = tm_floor_div(dt.unix_secs, 86400)
    let sod = tm_floor_mod(dt.unix_secs, 86400)
    let packed = tm_civil_pack(days)
    let wd = tm_floor_mod(days + 3, 7)

    let lut = c.d2_lut16
    buf_copy(dst, off, c.dow3, wd * 3, 3)
    dst[off + 3] = 44 // ','
    dst[off + 4] = 32 // ' '
    u8_put_le(dst, off + 5, 2, lut[packed & 255])
    dst[off + 7] = 32
    buf_copy(dst, off + 8, c.mon3, (((packed >> 8) & 255) - 1) * 3, 3)
    dst[off + 11] = 32
    mut p = tm_fmt_year(lut, packed >> 16, dst, off + 12)
    dst[p] = 32
    p = tm_fmt_hms_parts(lut, sod / 3600, (sod / 60) % 60, sod % 60, 0, 0, dst, p + 1)
    let _g = u8_write_str(dst, p, " GMT")
    return p + 4 - off
}

pub fn dur_fmt_iso(dur: Duration, mut dst: u8_buf, off: int) -> int {
    mut p = off
    mut total = dur.ns
    if total == 0 {
        return u8_write_str(dst, p, "PT0S")
    }
    if total < 0 {
        dst[p] = 45
        p += 1
        if total == (1 << 63) {
            p += u8_write_str(dst, p, "PT2562047H47M16.854775808S")
            return p - off
        }
        total = 0 - total
    }
    p += u8_write_str(dst, p, "PT")
    let total_s = total / 1000000000
    let rem_ns = total % 1000000000
    let hrs = total_s / 3600
    let mins = (total_s / 60) % 60
    let secs = total_s % 60
    if hrs > 0 {
        p += u8_write_int(dst, p, hrs)
        dst[p] = 72; p += 1
    }
    if mins > 0 {
        p += u8_write_int(dst, p, mins)
        dst[p] = 77; p += 1
    }
    if secs > 0 || rem_ns > 0 || (hrs == 0 && mins == 0) {
        p += u8_write_int(dst, p, secs)
        if rem_ns > 0 {
            dst[p] = 46; p += 1
            mut div = 100000000
            mut rem = rem_ns
            while div > 0 && rem > 0 {
                let d = (rem_ns / div) % 10
                dst[p] = 48 + d
                p += 1
                rem = rem_ns % div
                div = div / 10
            }
        }
        dst[p] = 83; p += 1
    }
    return p - off
}

pub fn date_to_str(c: TimeCodec, d: DateOnly) -> str {
    mut b = u8_buf(16)
    let n = date_fmt_iso(c, d, b, 0)
    return str_from_u8(b, 0, n)
}

pub fn time_to_str(c: TimeCodec, t: TimeOnly, frac_digits: int) -> str {
    mut b = u8_buf(24)
    let n = time_fmt_iso(c, t, frac_digits, b, 0)
    return str_from_u8(b, 0, n)
}

pub fn dt_to_rfc3339_str(c: TimeCodec, dt: DateTime, frac_digits: int) -> str {
    mut b = u8_buf(48)
    let n = dt_fmt_rfc3339(c, dt, frac_digits, b, 0)
    return str_from_u8(b, 0, n)
}

pub fn dt_to_http_str(c: TimeCodec, dt: DateTime) -> str {
    mut b = u8_buf(36)
    let n = dt_fmt_http_date(c, dt, b, 0)
    return str_from_u8(b, 0, n)
}

// ---------------------------------------------------------------------------
// 6. Zero-Alloc Strict Parsers (`date_parse_iso`, `time_parse_iso`, `dt_parse_rfc3339`, `dt_parse_http_date`)
// ---------------------------------------------------------------------------

fn tm_parse_dig2(src: u8_buf, p: int) -> int {
    let d0 = src[p] - 48
    let d1 = src[p + 1] - 48
    if d0 < 0 || d0 > 9 || d1 < 0 || d1 > 9 { return -1 }
    return d0 * 10 + d1
}

fn tm_parse_dig4(src: u8_buf, p: int) -> int {
    let hi = tm_parse_dig2(src, p)
    let lo = tm_parse_dig2(src, p + 2)
    if hi < 0 || lo < 0 { return -1 }
    return hi * 100 + lo
}

pub fn date_parse_iso(src: u8_buf, off: int, n: int, mut out_days: i64_buf) -> int {
    if n != 10 { return -1 }
    if src[off + 4] != 45 || src[off + 7] != 45 { return -1 }
    let y = tm_parse_dig4(src, off)
    let m = tm_parse_dig2(src, off + 5)
    let d = tm_parse_dig2(src, off + 8)
    if y < 0 || m < 0 || d < 0 { return -1 }
    return date_try_from_ymd(y, m, d, out_days)
}

// Parses `HH:MM:SS` plus optional `.frac` inside `src[off .. off + n]`.
pub fn time_parse_iso(src: u8_buf, off: int, n: int, mut out_ns: i64_buf) -> int {
    if n < 8 { return -1 }
    if src[off + 2] != 58 || src[off + 5] != 58 { return -1 }
    let hh = tm_parse_dig2(src, off)
    let mm = tm_parse_dig2(src, off + 3)
    let ss = tm_parse_dig2(src, off + 6)
    mut ns = 0
    if n > 8 {
        if src[off + 8] != 46 || n == 9 { return -1 }
        mut pos = off + 9
        let end = off + n
        mut scale = 100000000
        while pos < end {
            let dig = src[pos] - 48
            if dig < 0 || dig > 9 { return -1 }
            if scale > 0 {
                ns += dig * scale
                scale = scale / 10
            }
            pos += 1
        }
    }
    return time_try_from_hms_ns(hh, mm, ss, ns, out_ns)
}

// Strict RFC 3339 parser (`T`/`t`/` `, optional `.frac`, `Z`/`z`/`±HH:MM`/`±HHMM`).
// Writes out_triple[0]=unix_secs, [1]=nsec, [2]=offset_sec. Returns 0 or < 0.
pub fn dt_parse_rfc3339(src: u8_buf, off: int, n: int, mut out_triple: i64_buf) -> int {
    if n < 20 { return -1 }
    if src[off + 4] != 45 || src[off + 7] != 45 { return -1 }
    let sep = src[off + 10]
    if sep != 84 && sep != 116 && sep != 32 { return -1 }
    if src[off + 13] != 58 || src[off + 16] != 58 { return -1 }

    let y = tm_parse_dig4(src, off)
    let m = tm_parse_dig2(src, off + 5)
    let d = tm_parse_dig2(src, off + 8)
    let hh = tm_parse_dig2(src, off + 11)
    let mm = tm_parse_dig2(src, off + 14)
    let ss = tm_parse_dig2(src, off + 17)
    let dim = date_days_in_month(y, m)
    if y < 0 || dim <= 0 || d < 1 || d > dim { return -2 }
    if hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59 { return -2 }

    mut p = off + 19
    let end = off + n
    mut ns = 0
    if p < end && src[p] == 46 {
        p += 1
        if p >= end { return -3 }
        mut fdigits = 0
        mut scale = 100000000
        while p < end {
            let dig = src[p] - 48
            if dig < 0 || dig > 9 { break }
            if scale > 0 {
                ns += dig * scale
                scale = scale / 10
            }
            fdigits += 1
            p += 1
        }
        if fdigits == 0 { return -3 }
    }

    if p >= end { return -4 }
    mut offset_sec = 0
    let tz = src[p]
    if tz == 90 || tz == 122 {
        if p + 1 != end { return -4 }
        offset_sec = 0
    } else if tz == 43 || tz == 45 {
        let rem = end - (p + 1)
        mut th = -1
        mut tm = -1
        if rem == 5 && src[p + 3] == 58 {
            th = tm_parse_dig2(src, p + 1)
            tm = tm_parse_dig2(src, p + 4)
        } else if rem == 4 {
            th = tm_parse_dig2(src, p + 1)
            tm = tm_parse_dig2(src, p + 3)
        } else {
            return -4
        }
        if th < 0 || th > 23 || tm < 0 || tm > 59 { return -4 }
        offset_sec = (th * 60 + tm) * 60
        if tz == 45 { offset_sec = 0 - offset_sec }
    } else {
        return -4
    }

    let days = tm_days_from_civil(y, m, d)
    let local_s = days * 86400 + hh * 3600 + mm * 60 + ss
    out_triple[0] = local_s - offset_sec
    out_triple[1] = ns
    out_triple[2] = offset_sec
    return 0
}

fn tm_parse_month3(src: u8_buf, p: int) -> int {
    let c0 = src[p]
    let c1 = src[p + 1]
    let c2 = src[p + 2]
    if c0 == 74 && c1 == 97 && c2 == 110 { return 1 }  // Jan
    if c0 == 70 && c1 == 101 && c2 == 98 { return 2 }  // Feb
    if c0 == 77 && c1 == 97 && c2 == 114 { return 3 }  // Mar
    if c0 == 65 && c1 == 112 && c2 == 114 { return 4 } // Apr
    if c0 == 77 && c1 == 97 && c2 == 121 { return 5 }  // May
    if c0 == 74 && c1 == 117 && c2 == 110 { return 6 } // Jun
    if c0 == 74 && c1 == 117 && c2 == 108 { return 7 } // Jul
    if c0 == 65 && c1 == 117 && c2 == 103 { return 8 } // Aug
    if c0 == 83 && c1 == 101 && c2 == 112 { return 9 } // Sep
    if c0 == 79 && c1 == 99 && c2 == 116 { return 10 } // Oct
    if c0 == 78 && c1 == 111 && c2 == 118 { return 11 }// Nov
    if c0 == 68 && c1 == 101 && c2 == 99 { return 12 } // Dec
    return -1
}

// Parses exact 29-byte RFC 9110 IMF-fixdate: "Thu, 17 Dec 2026 10:24:43 GMT".
pub fn dt_parse_http_date(src: u8_buf, off: int, n: int, mut out_triple: i64_buf) -> int {
    if n != 29 { return -1 }
    if src[off + 3] != 44 || src[off + 4] != 32 || src[off + 7] != 32 || src[off + 11] != 32 || src[off + 16] != 32 || src[off + 25] != 32 {
        return -1
    }
    if src[off + 19] != 58 || src[off + 22] != 58 { return -1 }
    if u8_eq(src, off + 26, 3, "GMT") == 0 { return -1 }

    let d = tm_parse_dig2(src, off + 5)
    let m = tm_parse_month3(src, off + 8)
    let y = tm_parse_dig4(src, off + 12)
    let hh = tm_parse_dig2(src, off + 17)
    let mm = tm_parse_dig2(src, off + 20)
    let ss = tm_parse_dig2(src, off + 23)
    if y < 0 || m < 0 || d < 0 || hh < 0 || mm < 0 || ss < 0 { return -2 }
    return dt_try_from_ymd_hms(y, m, d, hh, mm, ss, 0, out_triple)
}

pub fn dt_parse_rfc3339_str(s: str, mut out_triple: i64_buf) -> int {
    let n = len(s)
    if n < 20 || n > 64 { return -1 }
    mut b = u8_buf(64)
    let _nw = u8_write_str(b, 0, s)
    return dt_parse_rfc3339(b, 0, n, out_triple)
}

pub fn dt_parse_http_date_str(s: str, mut out_triple: i64_buf) -> int {
    let n = len(s)
    if n != 29 { return -1 }
    mut b = u8_buf(32)
    let _nw = u8_write_str(b, 0, s)
    return dt_parse_http_date(b, 0, 29, out_triple)
}

