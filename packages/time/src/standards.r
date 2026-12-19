// ---------------------------------------------------------------------------
// 9. Popular Standards, Presets, ISO Duration Parser, ISO Week Date & DST Math
// ---------------------------------------------------------------------------

// `HH:mm` (5 bytes) & flexible time parser (`HH:mm`, `HH:mm:ss`, `HH:mm:ss.frac`)
pub fn time_fmt_hm(c: TimeCodec, t: TimeOnly, mut dst: u8_buf, off: int) -> int {
    let lut = c.d2_lut16
    let hh = t.ns_of_day / 3600000000000
    let mm = (t.ns_of_day / 60000000000) % 60
    u8_put_le(dst, off, 2, lut[hh])
    dst[off + 2] = 58
    u8_put_le(dst, off + 3, 2, lut[mm])
    return 5
}

pub fn time_parse_hm(src: u8_buf, off: int, n: int, mut out_ns: i64_buf) -> int {
    if n != 5 || src[off + 2] != 58 { return -1 }
    let hh = tm_parse_dig2(src, off)
    let mm = tm_parse_dig2(src, off + 3)
    return time_try_from_hms_ns(hh, mm, 0, 0, out_ns)
}

pub fn time_parse_flexible(src: u8_buf, off: int, n: int, mut out_ns: i64_buf) -> int {
    if n == 5 { return time_parse_hm(src, off, n, out_ns) }
    return time_parse_iso(src, off, n, out_ns)
}

// SQL timestamp (`YYYY-MM-DD HH:MM:SS[.frac]`)
pub fn dt_fmt_sql(c: TimeCodec, dt: DateTime, frac_digits: int, mut dst: u8_buf, off: int) -> int {
    let local_s = dt.unix_secs + dt.offset_sec
    let days = tm_floor_div(local_s, 86400)
    let sod = tm_floor_mod(local_s, 86400)
    let packed = tm_civil_pack(days)
    let lut = c.d2_lut16
    mut p = tm_fmt_ymd_parts(lut, packed >> 16, (packed >> 8) & 255, packed & 255, dst, off)
    dst[p] = 32
    p = tm_fmt_hms_parts(lut, sod / 3600, (sod / 60) % 60, sod % 60, dt.nsec, frac_digits, dst, p + 1)
    return p - off
}

pub fn dt_parse_sql(src: u8_buf, off: int, n: int, mut out_triple: i64_buf) -> int {
    if n < 19 { return -1 }
    if src[off + 4] != 45 || src[off + 7] != 45 || src[off + 10] != 32 || src[off + 13] != 58 || src[off + 16] != 58 {
        return -1
    }
    let y = tm_parse_dig4(src, off)
    let m = tm_parse_dig2(src, off + 5)
    let d = tm_parse_dig2(src, off + 8)
    let hh = tm_parse_dig2(src, off + 11)
    let mm = tm_parse_dig2(src, off + 14)
    let ss = tm_parse_dig2(src, off + 17)
    let dim = date_days_in_month(y, m)
    if y < 0 || dim <= 0 || d < 1 || d > dim || hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59 {
        return -2
    }
    mut ns = 0
    if n > 19 {
        if src[off + 19] != 46 || n == 20 { return -3 }
        mut pos = off + 20
        let end = off + n
        mut scale = 100000000
        while pos < end {
            let dig = src[pos] - 48
            if dig < 0 || dig > 9 { return -3 }
            if scale > 0 { ns += dig * scale; scale = scale / 10 }
            pos += 1
        }
    }
    let days = tm_days_from_civil(y, m, d)
    out_triple[0] = days * 86400 + hh * 3600 + mm * 60 + ss
    out_triple[1] = ns
    out_triple[2] = 0
    return 0
}

// `dd.MM.yyyy` (EU)
pub fn date_fmt_dmy_dot(c: TimeCodec, d: DateOnly, mut dst: u8_buf, off: int) -> int {
    let packed = tm_civil_pack(d.days)
    let lut = c.d2_lut16
    u8_put_le(dst, off, 2, lut[packed & 255])
    dst[off + 2] = 46
    u8_put_le(dst, off + 3, 2, lut[(packed >> 8) & 255])
    dst[off + 5] = 46
    return tm_fmt_year(lut, packed >> 16, dst, off + 6) - off
}

pub fn date_parse_dmy_dot(src: u8_buf, off: int, n: int, mut out_days: i64_buf) -> int {
    if n != 10 || src[off + 2] != 46 || src[off + 5] != 46 { return -1 }
    let d = tm_parse_dig2(src, off)
    let m = tm_parse_dig2(src, off + 3)
    let y = tm_parse_dig4(src, off + 6)
    return date_try_from_ymd(y, m, d, out_days)
}

// `MM/dd/yyyy` (US)
pub fn date_fmt_mdy_slash(c: TimeCodec, d: DateOnly, mut dst: u8_buf, off: int) -> int {
    let packed = tm_civil_pack(d.days)
    let lut = c.d2_lut16
    u8_put_le(dst, off, 2, lut[(packed >> 8) & 255])
    dst[off + 2] = 47
    u8_put_le(dst, off + 3, 2, lut[packed & 255])
    dst[off + 5] = 47
    return tm_fmt_year(lut, packed >> 16, dst, off + 6) - off
}

pub fn date_parse_mdy_slash(src: u8_buf, off: int, n: int, mut out_days: i64_buf) -> int {
    if n != 10 || src[off + 2] != 47 || src[off + 5] != 47 { return -1 }
    let m = tm_parse_dig2(src, off)
    let d = tm_parse_dig2(src, off + 3)
    let y = tm_parse_dig4(src, off + 6)
    return date_try_from_ymd(y, m, d, out_days)
}

// Compact ISO `yyyyMMdd` & `yyyyMMddTHHmmssZ`
pub fn date_fmt_compact(c: TimeCodec, d: DateOnly, mut dst: u8_buf, off: int) -> int {
    let packed = tm_civil_pack(d.days)
    let lut = c.d2_lut16
    let p = tm_fmt_year(lut, packed >> 16, dst, off)
    u8_put_le(dst, p, 2, lut[(packed >> 8) & 255])
    u8_put_le(dst, p + 2, 2, lut[packed & 255])
    return p + 4 - off
}

pub fn date_parse_compact(src: u8_buf, off: int, n: int, mut out_days: i64_buf) -> int {
    if n != 8 { return -1 }
    return date_try_from_ymd(tm_parse_dig4(src, off), tm_parse_dig2(src, off + 4), tm_parse_dig2(src, off + 6), out_days)
}

pub fn dt_fmt_compact_utc(c: TimeCodec, dt: DateTime, mut dst: u8_buf, off: int) -> int {
    let days = tm_floor_div(dt.unix_secs, 86400)
    let sod = tm_floor_mod(dt.unix_secs, 86400)
    let packed = tm_civil_pack(days)
    let lut = c.d2_lut16
    mut p = tm_fmt_year(lut, packed >> 16, dst, off)
    u8_put_le(dst, p, 2, lut[(packed >> 8) & 255])
    u8_put_le(dst, p + 2, 2, lut[packed & 255])
    dst[p + 4] = 84
    u8_put_le(dst, p + 5, 2, lut[sod / 3600])
    u8_put_le(dst, p + 7, 2, lut[(sod / 60) % 60])
    u8_put_le(dst, p + 9, 2, lut[sod % 60])
    dst[p + 11] = 90
    return p + 12 - off
}

pub fn dt_parse_compact_utc(src: u8_buf, off: int, n: int, mut out_triple: i64_buf) -> int {
    if n != 16 || src[off + 8] != 84 || src[off + 15] != 90 { return -1 }
    return dt_try_from_ymd_hms(
        tm_parse_dig4(src, off),
        tm_parse_dig2(src, off + 4),
        tm_parse_dig2(src, off + 6),
        tm_parse_dig2(src, off + 9),
        tm_parse_dig2(src, off + 11),
        tm_parse_dig2(src, off + 13),
        0,
        out_triple
    )
}

// RFC 2822 / RFC 5322 (`Thu, 17 Dec 2026 14:24:43 +0400`)
pub fn dt_fmt_rfc2822(c: TimeCodec, dt: DateTime, mut dst: u8_buf, off: int) -> int {
    let local_s = dt.unix_secs + dt.offset_sec
    let days = tm_floor_div(local_s, 86400)
    let sod = tm_floor_mod(local_s, 86400)
    let packed = tm_civil_pack(days)
    let wd = tm_floor_mod(days + 3, 7)
    let lut = c.d2_lut16
    buf_copy(dst, off, c.dow3, wd * 3, 3)
    dst[off + 3] = 44
    dst[off + 4] = 32
    u8_put_le(dst, off + 5, 2, lut[packed & 255])
    dst[off + 7] = 32
    buf_copy(dst, off + 8, c.mon3, (((packed >> 8) & 255) - 1) * 3, 3)
    dst[off + 11] = 32
    mut p = tm_fmt_year(lut, packed >> 16, dst, off + 12)
    dst[p] = 32
    p = tm_fmt_hms_parts(lut, sod / 3600, (sod / 60) % 60, sod % 60, 0, 0, dst, p + 1)
    dst[p] = 32
    p = tm_fmt_tz_off_into(lut, dt.offset_sec, 26, dst, p + 1)
    return p - off
}

pub fn dt_to_rfc2822_str(c: TimeCodec, dt: DateTime) -> str {
    mut b = u8_buf(48)
    let n = dt_fmt_rfc2822(c, dt, b, 0)
    return str_from_u8(b, 0, n)
}

pub fn dt_parse_rfc2822(src: u8_buf, off: int, n: int, mut out_triple: i64_buf) -> int {
    let end = off + n
    mut p = off
    while p < end && src[p] == 32 { p += 1 }
    mut pr = i64_buf(4)
    if p + 4 < end && src[p + 3] == 44 {
        let wd = tm_parse_dow_name(src, p, end, 0, pr)
        if wd < 0 { return -1 }
        p += 4
        while p < end && src[p] == 32 { p += 1 }
    }
    if tm_parse_uint_range(src, p, end, 1, 2, pr) != 0 { return -2 }
    let d = pr[0]; p = pr[1]
    if p >= end || src[p] != 32 { return -2 }
    while p < end && src[p] == 32 { p += 1 }

    let m = tm_parse_month_name(src, p, end, 0, pr)
    if m < 0 { return -2 }
    p = pr[0]
    if p >= end || src[p] != 32 { return -2 }
    while p < end && src[p] == 32 { p += 1 }

    if tm_parse_uint_range(src, p, end, 2, 4, pr) != 0 { return -2 }
    mut y = pr[0]
    if pr[1] - p == 2 {
        if y >= 50 { y = 1900 + y } else { y = 2000 + y }
    }
    p = pr[1]
    if p >= end || src[p] != 32 { return -2 }
    while p < end && src[p] == 32 { p += 1 }

    if p + 5 > end || src[p + 2] != 58 { return -3 }
    let hh = tm_parse_dig2(src, p)
    let mm = tm_parse_dig2(src, p + 3)
    p += 5
    mut ss = 0
    if p < end && src[p] == 58 {
        if p + 3 > end { return -3 }
        ss = tm_parse_dig2(src, p + 1)
        p += 3
    }
    if p >= end || src[p] != 32 { return -4 }
    while p < end && src[p] == 32 { p += 1 }

    if tm_parse_tz_named_or_num(src, p, end, 28, pr) != 0 { return -4 }
    let osec = pr[0]
    p = pr[1]
    while p < end && src[p] == 32 { p += 1 }
    if p != end { return -4 }
    return dt_try_from_ymd_hms(y, m, d, hh, mm, ss, osec, out_triple)
}

pub fn dt_parse_rfc2822_str(s: str, mut out_triple: i64_buf) -> int {
    let n = len(s)
    if n < 18 || n > 64 { return -1 }
    mut b = u8_buf(64)
    let _w = u8_write_str(b, 0, s)
    return dt_parse_rfc2822(b, 0, n, out_triple)
}

// RFC 9110 All-3 HTTP-Date Parser (`IMF-fixdate`, RFC 850, `asctime`)
fn tm_parse_http_rfc850(src: u8_buf, off: int, n: int, mut out_triple: i64_buf) -> int {
    let end = off + n
    mut pr = i64_buf(4)
    let wd = tm_parse_dow_name(src, off, end, 1, pr)
    if wd < 0 { return -1 }
    let p = pr[0]
    // ", dd-MMM-yy HH:mm:ss GMT" -> exact 24 bytes after weekday
    if end - p != 24 { return -1 }
    if src[p] != 44 || src[p + 1] != 32 || src[p + 4] != 45 || src[p + 8] != 45 || src[p + 11] != 32 { return -1 }
    if src[p + 14] != 58 || src[p + 17] != 58 || src[p + 20] != 32 { return -1 }
    if u8_eq(src, p + 21, 3, "GMT") == 0 { return -1 }
    let d = tm_parse_dig2(src, p + 2)
    let m = tm_parse_month3(src, p + 5)
    let yy = tm_parse_dig2(src, p + 9)
    let hh = tm_parse_dig2(src, p + 12)
    let mm = tm_parse_dig2(src, p + 15)
    let ss = tm_parse_dig2(src, p + 18)
    if yy < 0 || m < 0 || d < 0 || hh < 0 || mm < 0 || ss < 0 { return -2 }
    mut y = 2000 + yy
    if yy >= 70 { y = 1900 + yy }
    return dt_try_from_ymd_hms(y, m, d, hh, mm, ss, 0, out_triple)
}

fn tm_parse_http_asctime(src: u8_buf, off: int, n: int, mut out_triple: i64_buf) -> int {
    // Exact 24 bytes: "Sun Nov  6 08:49:37 1994"
    if n != 24 { return -1 }
    if src[off + 3] != 32 || src[off + 7] != 32 || src[off + 10] != 32 || src[off + 13] != 58 || src[off + 16] != 58 || src[off + 19] != 32 {
        return -1
    }
    mut pr = i64_buf(4)
    if tm_parse_dow_name(src, off, off + 3, 0, pr) < 0 { return -1 }
    let m = tm_parse_month3(src, off + 4)
    mut d = -1
    if src[off + 8] == 32 {
        let d1 = src[off + 9] - 48
        if d1 >= 1 && d1 <= 9 { d = d1 }
    } else {
        d = tm_parse_dig2(src, off + 8)
    }
    let hh = tm_parse_dig2(src, off + 11)
    let mm = tm_parse_dig2(src, off + 14)
    let ss = tm_parse_dig2(src, off + 17)
    let y = tm_parse_dig4(src, off + 20)
    if y < 0 || m < 0 || d < 0 || hh < 0 || mm < 0 || ss < 0 { return -2 }
    return dt_try_from_ymd_hms(y, m, d, hh, mm, ss, 0, out_triple)
}

pub fn dt_parse_http_date_any(src: u8_buf, off: int, n: int, mut out_triple: i64_buf) -> int {
    if dt_parse_http_date(src, off, n, out_triple) == 0 { return 0 }
    if tm_parse_http_rfc850(src, off, n, out_triple) == 0 { return 0 }
    return tm_parse_http_asctime(src, off, n, out_triple)
}

pub fn dt_parse_http_date_any_str(s: str, mut out_triple: i64_buf) -> int {
    let n = len(s)
    if n < 24 || n > 48 { return -1 }
    mut b = u8_buf(48)
    let _w = u8_write_str(b, 0, s)
    return dt_parse_http_date_any(b, 0, n, out_triple)
}

// ISO 8601 Duration Parser (`[+|-]P[<d>D][T[<h>H][<m>M][<s>[.<frac>]S]]`)
pub fn dur_parse_iso(src: u8_buf, off: int, n: int, mut out_ns: i64_buf) -> int {
    if n < 3 { return -1 }
    mut p = off
    let end = off + n
    mut neg = 0
    if src[p] == 45 { neg = 1; p += 1 }
    else if src[p] == 43 { p += 1 }
    if p >= end || src[p] != 80 { return -1 }
    p += 1
    if p >= end { return -1 }

    mut total_ns = 0
    mut in_time = 0
    mut comps = 0
    mut pr = i64_buf(4)
    while p < end {
        if src[p] == 84 {
            if in_time == 1 { return -2 }
            in_time = 1
            p += 1
            if p >= end { return -2 }
        } else {
            if tm_parse_uint_range(src, p, end, 1, 12, pr) != 0 { return -3 }
            let val = pr[0]
            p = pr[1]
            if p >= end { return -3 }
            let unit = src[p]
            if in_time == 0 {
                if unit == 68 {
                    if val > (9223372036854775807 - total_ns) / 86400000000000 { return -4 }
                    total_ns += val * 86400000000000; p += 1
                } else if unit == 87 {
                    if val > (9223372036854775807 - total_ns) / 604800000000000 { return -4 }
                    total_ns += val * 604800000000000; p += 1
                } else { return -3 }
            } else {
                if unit == 72 {
                    if val > (9223372036854775807 - total_ns) / 3600000000000 { return -4 }
                    total_ns += val * 3600000000000; p += 1
                } else if unit == 77 {
                    if val > (9223372036854775807 - total_ns) / 60000000000 { return -4 }
                    total_ns += val * 60000000000; p += 1
                } else if unit == 83 {
                    if val > (9223372036854775807 - total_ns) / 1000000000 { return -4 }
                    total_ns += val * 1000000000; p += 1
                } else if unit == 46 {
                    if val > (9223372036854775807 - total_ns) / 1000000000 { return -4 }
                    total_ns += val * 1000000000
                    p += 1
                    mut scale = 100000000
                    mut fcnt = 0
                    while p < end {
                        let d = src[p] - 48
                        if d < 0 || d > 9 { break }
                        if scale > 0 {
                            let add = d * scale
                            if add > 9223372036854775807 - total_ns { return -4 }
                            total_ns += add
                            scale = scale / 10
                        }
                        fcnt += 1
                        p += 1
                    }
                    if fcnt == 0 || p >= end || src[p] != 83 { return -3 }
                    p += 1
                } else { return -3 }
            }
            comps += 1
        }
    }
    if comps == 0 { return -4 }
    if neg == 1 { total_ns = 0 - total_ns }
    out_ns[0] = total_ns
    return 0
}

pub fn dur_parse_iso_str(s: str, mut out_ns: i64_buf) -> int {
    let n = len(s)
    if n < 3 || n > 64 { return -1 }
    mut b = u8_buf(64)
    let _w = u8_write_str(b, 0, s)
    return dur_parse_iso(b, 0, n, out_ns)
}

// ISO 8601 Week Date (`YYYY-Www-D`) & Calendar Helpers
pub fn date_iso_week_into(d: DateOnly, mut out: i64_buf) -> int {
    let wd = date_weekday(d)
    let thu_days = d.days + (4 - wd)
    let iso_year = tm_civil_pack(thu_days) >> 16
    let jan1 = tm_days_from_civil(iso_year, 1, 1)
    let iso_week = ((thu_days - jan1) / 7) + 1
    out[0] = iso_year
    out[1] = iso_week
    out[2] = wd
    return 0
}

pub fn date_from_iso_week(iso_year: int, iso_week: int, iso_wd: int) -> DateOnly {
    let jan4 = date_from_ymd(iso_year, 1, 4)
    let mon1 = jan4.days - (date_weekday(jan4) - 1)
    return DateOnly { days: mon1 + (iso_week - 1) * 7 + (iso_wd - 1) }
}

pub fn date_fmt_iso_week(c: TimeCodec, d: DateOnly, mut dst: u8_buf, off: int) -> int {
    mut iw = i64_buf(4)
    let _rc = date_iso_week_into(d, iw)
    let lut = c.d2_lut16
    mut p = tm_fmt_year(lut, iw[0], dst, off)
    dst[p] = 45; dst[p + 1] = 87
    u8_put_le(dst, p + 2, 2, lut[iw[1]])
    dst[p + 4] = 45
    dst[p + 5] = 48 + iw[2]
    return p + 6 - off
}

pub fn date_parse_iso_week(src: u8_buf, off: int, n: int, mut out_days: i64_buf) -> int {
    if n != 10 || src[off + 4] != 45 || src[off + 5] != 87 || src[off + 8] != 45 { return -1 }
    let iy = tm_parse_dig4(src, off)
    let iw = tm_parse_dig2(src, off + 6)
    let id = src[off + 9] - 48
    if iy < 0 || iw < 1 || iw > 53 || id < 1 || id > 7 { return -2 }
    let res = date_from_iso_week(iy, iw, id)
    mut chk = i64_buf(4)
    let _rc = date_iso_week_into(res, chk)
    if chk[0] != iy || chk[1] != iw { return -3 }
    out_days[0] = res.days
    return 0
}

pub fn date_quarter(d: DateOnly) -> int {
    return (date_month(d) - 1) / 3 + 1
}

pub fn date_start_of_month(d: DateOnly) -> DateOnly {
    let packed = tm_civil_pack(d.days)
    return date_from_ymd(packed >> 16, (packed >> 8) & 255, 1)
}

pub fn date_end_of_month(d: DateOnly) -> DateOnly {
    let packed = tm_civil_pack(d.days)
    let y = packed >> 16
    let m = (packed >> 8) & 255
    return date_from_ymd(y, m, date_days_in_month(y, m))
}

pub fn date_start_of_year(d: DateOnly) -> DateOnly {
    return date_from_ymd(date_year(d), 1, 1)
}

pub fn date_end_of_year(d: DateOnly) -> DateOnly {
    return date_from_ymd(date_year(d), 12, 31)
}

// DST-Aware Calendar Arithmetic in `TimeZone` (preserves wall-clock time across DST jumps)
pub fn dt_add_days_in_tz(dt: DateTime, days: int, tz: TimeZone, disambig: int) -> DateTime {
    let z = dt_in_tz(dt, tz)
    mut p = i64_buf(10)
    let _rc = dt_parts_into(z, p)
    let nd = date_add_days(date_from_ymd(p[0], p[1], p[2]), days)
    mut ymd = i64_buf(4)
    let _r2 = date_ymd_into(nd, ymd)
    let res = dt_from_local_in_tz(ymd[0], ymd[1], ymd[2], p[3], p[4], p[5], tz, disambig)
    return DateTime { unix_secs: res.unix_secs, nsec: z.nsec, offset_sec: res.offset_sec }
}

pub fn dt_add_months_in_tz(dt: DateTime, months: int, tz: TimeZone, disambig: int) -> DateTime {
    let z = dt_in_tz(dt, tz)
    mut p = i64_buf(10)
    let _rc = dt_parts_into(z, p)
    let nd = date_add_months(date_from_ymd(p[0], p[1], p[2]), months)
    mut ymd = i64_buf(4)
    let _r2 = date_ymd_into(nd, ymd)
    let res = dt_from_local_in_tz(ymd[0], ymd[1], ymd[2], p[3], p[4], p[5], tz, disambig)
    return DateTime { unix_secs: res.unix_secs, nsec: z.nsec, offset_sec: res.offset_sec }
}
