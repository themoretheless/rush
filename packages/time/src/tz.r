// ---------------------------------------------------------------------------
// 7. IANA TimeZone & UTC (`TimeZone`, RFC 8536 TZif v1/v2/v3, POSIX TZ DST, RFC 9557)
// ---------------------------------------------------------------------------
//
// `meta` i64_buf(8):
//   [0] valid (1/0)
//   [1] timecnt
//   [2] typecnt
//   [3] default_tt (first standard ttinfo index, or 0)
//   [4] has_posix (1/0)
//   [5] kind (0 = UTC fast-path, 1 = fixed offset fast-path, 2 = full TZif)
//   [6] fixed_off
//   [7] fixed_abbr_len
//
// `posix` i64_buf(20):
//   [0] std_off (seconds east of UTC; inverted from POSIX TZ sign)
//   [1] std_abbr_off, [2] std_abbr_len
//   [3] has_dst (1/0)
//   [4] dst_off (seconds east of UTC)
//   [5] dst_abbr_off, [6] dst_abbr_len
//   [7..11]  start rule: [7]=kind(1=Mm.w.d, 2=Jn, 3=n), [8]=a, [9]=b, [10]=c, [11]=time_sec
//   [12..16] end rule:   [12]=kind, [13]=a, [14]=b, [15]=c, [16]=time_sec

struct TimeZone {
    name: str,
    trans_times: i64_buf,
    trans_types: u8_buf,
    tt_utoff: i64_buf,
    tt_isdst: u8_buf,
    tt_abbr_off: i64_buf,
    tt_abbr_len: i64_buf,
    abbr_buf: u8_buf,
    meta: i64_buf,
    posix: i64_buf
}

fn tm_be_u32(b: u8_buf, p: int) -> int {
    return ((b[p] & 255) << 24) + ((b[p + 1] & 255) << 16) + ((b[p + 2] & 255) << 8) + (b[p + 3] & 255)
}

fn tm_be_i32(b: u8_buf, p: int) -> int {
    let u = tm_be_u32(b, p)
    if u >= 2147483648 { return u - 4294967296 }
    return u
}

fn tm_be_i64(b: u8_buf, p: int) -> int {
    return (tm_be_u32(b, p) << 32) + tm_be_u32(b, p + 4)
}

fn tm_tz_invalid(name: str) -> TimeZone {
    mut tt = i64_buf(1)
    mut ttp = u8_buf(1)
    mut uo = i64_buf(1)
    mut id = u8_buf(1)
    mut ao = i64_buf(1)
    mut al = i64_buf(1)
    mut ab = u8_buf(1)
    mut m = i64_buf(8)
    mut px = i64_buf(20)
    return TimeZone {
        name: name,
        trans_times: tt,
        trans_types: ttp,
        tt_utoff: uo,
        tt_isdst: id,
        tt_abbr_off: ao,
        tt_abbr_len: al,
        abbr_buf: ab,
        meta: m,
        posix: px
    }
}

fn tm_is_ascii_alpha(ch: int) -> int {
    if (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) { return 1 }
    return 0
}

fn tm_posix_read_abbr(
    src: u8_buf,
    pos: int,
    end: int,
    mut abbr_buf: u8_buf,
    abbr_cursor: int,
    mut out_span: i64_buf
) -> int {
    if pos >= end { return -1 }
    mut p = pos
    mut c = abbr_cursor
    mut slen = 0
    if src[p] == 60 {
        // Angle-bracketed abbreviation: <+04>, <-03>, etc.
        p += 1
        let start_p = p
        while p < end && src[p] != 62 {
            if c + 1 >= len(abbr_buf) { return -1 }
            abbr_buf[c] = src[p]
            c += 1
            slen += 1
            p += 1
        }
        if p >= end || slen < 1 || start_p >= end { return -1 }
        p += 1 // skip '>'
    } else {
        while p < end && tm_is_ascii_alpha(src[p]) == 1 {
            if c + 1 >= len(abbr_buf) { return -1 }
            abbr_buf[c] = src[p]
            c += 1
            slen += 1
            p += 1
        }
        if slen < 3 { return -1 }
    }
    abbr_buf[c] = 0
    out_span[0] = abbr_cursor
    out_span[1] = slen
    out_span[2] = c + 1
    return p
}

fn tm_posix_read_hms(src: u8_buf, pos: int, end: int, mut out_sec: i64_buf) -> int {
    if pos >= end { return -1 }
    mut p = pos
    mut neg = 0
    if src[p] == 45 {
        neg = 1
        p += 1
    } else if src[p] == 43 {
        p += 1
    }
    if p >= end { return -1 }
    mut hrs = 0
    mut hdig = 0
    while p < end && hdig < 3 {
        let d = src[p] - 48
        if d < 0 || d > 9 { break }
        hrs = hrs * 10 + d
        hdig += 1
        p += 1
    }
    if hdig == 0 { return -1 }
    mut mins = 0
    mut secs = 0
    if p < end && src[p] == 58 {
        p += 1
        if p + 2 > end { return -1 }
        mins = tm_parse_dig2(src, p)
        if mins < 0 || mins > 59 { return -1 }
        p += 2
        if p < end && src[p] == 58 {
            p += 1
            if p + 2 > end { return -1 }
            secs = tm_parse_dig2(src, p)
            if secs < 0 || secs > 59 { return -1 }
            p += 2
        }
    }
    mut total = hrs * 3600 + mins * 60 + secs
    if neg == 1 { total = 0 - total }
    out_sec[0] = total
    return p
}

fn tm_posix_read_uint(src: u8_buf, pos: int, end: int, mut out_val: i64_buf) -> int {
    mut p = pos
    mut val = 0
    mut digs = 0
    while p < end {
        let d = src[p] - 48
        if d < 0 || d > 9 { break }
        val = val * 10 + d
        digs += 1
        p += 1
    }
    if digs == 0 { return -1 }
    out_val[0] = val
    return p
}

fn tm_posix_read_rule(src: u8_buf, pos: int, end: int, mut posix: i64_buf, base: int) -> int {
    if pos >= end { return -1 }
    mut p = pos
    mut tmp = i64_buf(2)
    if src[p] == 77 {
        // Mm.w.d
        p += 1
        p = tm_posix_read_uint(src, p, end, tmp)
        if p < 0 || tmp[0] < 1 || tmp[0] > 12 { return -1 }
        let m = tmp[0]
        if p >= end || src[p] != 46 { return -1 }
        p += 1
        p = tm_posix_read_uint(src, p, end, tmp)
        if p < 0 || tmp[0] < 1 || tmp[0] > 5 { return -1 }
        let w = tmp[0]
        if p >= end || src[p] != 46 { return -1 }
        p += 1
        p = tm_posix_read_uint(src, p, end, tmp)
        if p < 0 || tmp[0] < 0 || tmp[0] > 6 { return -1 }
        let d = tmp[0]
        posix[base] = 1
        posix[base + 1] = m
        posix[base + 2] = w
        posix[base + 3] = d
    } else if src[p] == 74 {
        // Jn (1..365, Feb 29 not counted)
        p += 1
        p = tm_posix_read_uint(src, p, end, tmp)
        if p < 0 || tmp[0] < 1 || tmp[0] > 365 { return -1 }
        posix[base] = 2
        posix[base + 1] = tmp[0]
        posix[base + 2] = 0
        posix[base + 3] = 0
    } else {
        // n (0..365, zero-based Julian day including Feb 29)
        p = tm_posix_read_uint(src, p, end, tmp)
        if p < 0 || tmp[0] < 0 || tmp[0] > 365 { return -1 }
        posix[base] = 3
        posix[base + 1] = tmp[0]
        posix[base + 2] = 0
        posix[base + 3] = 0
    }

    mut tsec = 7200 // default 02:00:00
    if p < end && src[p] == 47 {
        p += 1
        p = tm_posix_read_hms(src, p, end, tmp)
        if p < 0 { return -1 }
        tsec = tmp[0]
    }
    posix[base + 4] = tsec
    return p
}

fn tm_parse_posix_tz(
    src: u8_buf,
    start: int,
    end: int,
    mut abbr_buf: u8_buf,
    abbr_cursor: int,
    mut posix: i64_buf
) -> int {
    mut span = i64_buf(4)
    mut tmp = i64_buf(2)
    mut cur = abbr_cursor
    mut p = tm_posix_read_abbr(src, start, end, abbr_buf, cur, span)
    if p < 0 { return -1 }
    posix[1] = span[0]
    posix[2] = span[1]
    cur = span[2]

    p = tm_posix_read_hms(src, p, end, tmp)
    if p < 0 { return -1 }
    // POSIX TZ offset sign is inverted relative to UTC east-positive offset.
    let std_off = 0 - tmp[0]
    posix[0] = std_off

    if p >= end {
        posix[3] = 0
        return cur
    }

    // Read DST abbreviation
    p = tm_posix_read_abbr(src, p, end, abbr_buf, cur, span)
    if p < 0 { return -1 }
    posix[3] = 1
    posix[5] = span[0]
    posix[6] = span[1]
    cur = span[2]

    mut dst_off = std_off + 3600
    if p < end && src[p] != 44 {
        p = tm_posix_read_hms(src, p, end, tmp)
        if p < 0 { return -1 }
        dst_off = 0 - tmp[0]
    }
    posix[4] = dst_off

    if p >= end || src[p] != 44 { return -1 }
    p += 1
    p = tm_posix_read_rule(src, p, end, posix, 7)
    if p < 0 { return -1 }
    if p >= end || src[p] != 44 { return -1 }
    p += 1
    p = tm_posix_read_rule(src, p, end, posix, 12)
    if p < 0 { return -1 }
    if p != end { return -1 }
    return cur
}

fn tm_posix_transition_utc(year: int, posix: i64_buf, base: int, prev_off: int) -> int {
    let kind = posix[base]
    let a = posix[base + 1]
    let b = posix[base + 2]
    let c = posix[base + 3]
    let tsec = posix[base + 4]
    mut day_epoch = 0
    if kind == 1 {
        let days1 = tm_days_from_civil(year, a, 1)
        // 1970-01-01 was Thursday (4 in 0=Sun..6=Sat)
        let dow1 = tm_floor_mod(days1 + 4, 7)
        let delta = tm_floor_mod(c - dow1, 7)
        mut day = 1 + delta + (b - 1) * 7
        let dim = date_days_in_month(year, a)
        while day > dim { day -= 7 }
        day_epoch = days1 + day - 1
    } else if kind == 2 {
        let jan1 = tm_days_from_civil(year, 1, 1)
        mut doy = a - 1
        if date_is_leap_year(year) == 1 && a >= 60 { doy += 1 }
        day_epoch = jan1 + doy
    } else {
        day_epoch = tm_days_from_civil(year, 1, 1) + a
    }
    return day_epoch * 86400 + tsec - prev_off
}

fn tm_year_from_days(days: int) -> int {
    let z = days + 719468
    let era = tm_floor_div(z, 146097)
    let doe = z - era * 146097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let y = yoe + era * 400
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    if mp >= 10 { return y + 1 }
    return y
}

fn tm_eval_posix_is_dst(posix: i64_buf, unix_secs: int) -> int {
    if posix[3] == 0 { return 0 }
    let std_off = posix[0]
    let dst_off = posix[4]
    let days = tm_floor_div(unix_secs + std_off, 86400)
    let year = tm_year_from_days(days)
    let t_start = tm_posix_transition_utc(year, posix, 7, std_off)
    let t_end = tm_posix_transition_utc(year, posix, 12, dst_off)
    if t_start < t_end {
        if unix_secs >= t_start && unix_secs < t_end { return 1 }
        return 0
    }
    // Southern hemisphere: DST spans across Jan 1 (start in spring Oct, end in autumn Apr)
    if unix_secs < t_end || unix_secs >= t_start { return 1 }
    return 0
}

fn tm_eval_posix_at(posix: i64_buf, unix_secs: int, mut out_info: i64_buf) -> int {
    if tm_eval_posix_is_dst(posix, unix_secs) == 1 {
        out_info[0] = posix[4]
        out_info[1] = 1
        out_info[2] = posix[5]
        out_info[3] = posix[6]
    } else {
        out_info[0] = posix[0]
        out_info[1] = 0
        out_info[2] = posix[1]
        out_info[3] = posix[2]
    }
    return 0
}

pub fn tz_utc() -> TimeZone {
    mut tt = i64_buf(1)
    mut ttp = u8_buf(1)
    mut uo = i64_buf(1)
    mut id = u8_buf(1)
    mut ao = i64_buf(1)
    mut al = i64_buf(1)
    al[0] = 3
    mut ab = u8_buf(8)
    let _w = u8_write_str(ab, 0, "UTC")
    ab[3] = 0
    mut m = i64_buf(8)
    m[0] = 1
    m[2] = 1
    m[5] = 0
    m[7] = 3
    mut px = i64_buf(20)
    return TimeZone {
        name: "UTC",
        trans_times: tt,
        trans_types: ttp,
        tt_utoff: uo,
        tt_isdst: id,
        tt_abbr_off: ao,
        tt_abbr_len: al,
        abbr_buf: ab,
        meta: m,
        posix: px
    }
}

pub fn tz_fixed(name: str, offset_sec: int) -> TimeZone {
    if offset_sec < -86399 || offset_sec > 86399 {
        return tm_tz_invalid(name)
    }
    let nlen = len(name)
    if nlen <= 0 || nlen > 63 {
        return tm_tz_invalid(name)
    }
    mut tt = i64_buf(1)
    mut ttp = u8_buf(1)
    mut uo = i64_buf(1)
    uo[0] = offset_sec
    mut id = u8_buf(1)
    mut ao = i64_buf(1)
    mut al = i64_buf(1)
    al[0] = nlen
    mut ab = u8_buf(68)
    let _w = u8_write_str(ab, 0, name)
    ab[nlen] = 0
    mut m = i64_buf(8)
    m[0] = 1
    m[2] = 1
    m[5] = 1
    m[6] = offset_sec
    m[7] = nlen
    mut px = i64_buf(20)
    return TimeZone {
        name: name,
        trans_times: tt,
        trans_types: ttp,
        tt_utoff: uo,
        tt_isdst: id,
        tt_abbr_off: ao,
        tt_abbr_len: al,
        abbr_buf: ab,
        meta: m,
        posix: px
    }
}

pub fn tz_from_tzif_bytes(name: str, buf: u8_buf, n: int) -> TimeZone {
    if n < 44 { return tm_tz_invalid(name) }
    if buf[0] != 84 || buf[1] != 90 || buf[2] != 105 || buf[3] != 102 {
        return tm_tz_invalid(name)
    }
    let ver = buf[4]
    let isut1 = tm_be_u32(buf, 20)
    let isstd1 = tm_be_u32(buf, 24)
    let leap1 = tm_be_u32(buf, 28)
    let time1 = tm_be_u32(buf, 32)
    let type1 = tm_be_u32(buf, 36)
    let char1 = tm_be_u32(buf, 40)

    mut hdr_off = 0
    mut use64 = 0
    if ver == 50 || ver == 51 {
        let v1_data = time1 * 5 + type1 * 6 + char1 + leap1 * 8 + isstd1 + isut1
        hdr_off = 44 + v1_data
        if hdr_off + 44 > n { return tm_tz_invalid(name) }
        if buf[hdr_off] != 84 || buf[hdr_off + 1] != 90 || buf[hdr_off + 2] != 105 || buf[hdr_off + 3] != 102 {
            return tm_tz_invalid(name)
        }
        use64 = 1
    }

    let isutcnt = tm_be_u32(buf, hdr_off + 20)
    let isstdcnt = tm_be_u32(buf, hdr_off + 24)
    let leapcnt = tm_be_u32(buf, hdr_off + 28)
    let timecnt = tm_be_u32(buf, hdr_off + 32)
    let typecnt = tm_be_u32(buf, hdr_off + 36)
    let charcnt = tm_be_u32(buf, hdr_off + 40)

    if typecnt <= 0 || timecnt > 65536 || typecnt > 4096 || charcnt > 16384 {
        return tm_tz_invalid(name)
    }

    let tsize = 4 + use64 * 4
    let lsize = 8 + use64 * 4
    mut data_off = hdr_off + 44
    let total_data = timecnt * tsize + timecnt + typecnt * 6 + charcnt + leapcnt * lsize + isstdcnt + isutcnt
    if data_off + total_data > n { return tm_tz_invalid(name) }

    mut tt_alloc = timecnt
    if tt_alloc < 1 { tt_alloc = 1 }
    mut trans_times = i64_buf(tt_alloc)
    mut trans_types = u8_buf(tt_alloc)

    mut p = data_off
    mut i = 0
    while i < timecnt {
        if use64 == 1 {
            trans_times[i] = tm_be_i64(buf, p)
        } else {
            trans_times[i] = tm_be_i32(buf, p)
        }
        p += tsize
        i += 1
    }

    i = 0
    while i < timecnt {
        let tidx = buf[p + i] & 255
        if tidx >= typecnt { return tm_tz_invalid(name) }
        trans_types[i] = tidx
        i += 1
    }
    p += timecnt

    let tt_off = p
    let char_off = tt_off + typecnt * 6
    mut abbr_buf = u8_buf(charcnt + 96)
    i = 0
    while i < charcnt {
        abbr_buf[i] = buf[char_off + i]
        i += 1
    }
    abbr_buf[charcnt] = 0

    mut tt_utoff = i64_buf(typecnt)
    mut tt_isdst = u8_buf(typecnt)
    mut tt_abbr_off = i64_buf(typecnt)
    mut tt_abbr_len = i64_buf(typecnt)
    mut def_tt = -1

    i = 0
    while i < typecnt {
        let ep = tt_off + i * 6
        tt_utoff[i] = tm_be_i32(buf, ep)
        let dst_flag = buf[ep + 4] & 255
        tt_isdst[i] = dst_flag
        if def_tt < 0 && dst_flag == 0 { def_tt = i }
        let didx = buf[ep + 5] & 255
        if didx >= charcnt { return tm_tz_invalid(name) }
        mut alen = 0
        while didx + alen < charcnt && abbr_buf[didx + alen] != 0 {
            alen += 1
        }
        tt_abbr_off[i] = didx
        tt_abbr_len[i] = alen
        i += 1
    }
    if def_tt < 0 { def_tt = 0 }

    mut has_posix = 0
    mut posix = i64_buf(20)
    if use64 == 1 {
        let f_start = data_off + total_data
        if f_start + 2 <= n && buf[f_start] == 10 {
            mut f_end = f_start + 1
            while f_end < n && buf[f_end] != 10 {
                f_end += 1
            }
            if f_end < n && f_end > f_start + 1 {
                let p_cur = tm_parse_posix_tz(buf, f_start + 1, f_end, abbr_buf, charcnt + 1, posix)
                if p_cur >= 0 { has_posix = 1 }
            }
        }
    }

    mut meta = i64_buf(8)
    meta[0] = 1
    meta[1] = timecnt
    meta[2] = typecnt
    meta[3] = def_tt
    meta[4] = has_posix
    meta[5] = 2
    meta[6] = 0
    meta[7] = charcnt

    return TimeZone {
        name: name,
        trans_times: trans_times,
        trans_types: trans_types,
        tt_utoff: tt_utoff,
        tt_isdst: tt_isdst,
        tt_abbr_off: tt_abbr_off,
        tt_abbr_len: tt_abbr_len,
        abbr_buf: abbr_buf,
        meta: meta,
        posix: posix
    }
}

pub fn tz_load_file(name: str, path: str) -> TimeZone {
    let real_p = io_realpath(path)
    mut target = path
    if len(real_p) > 0 { target = real_p }
    let fd = io_open(target, 0)
    if fd < 0 { return tm_tz_invalid(name) }
    let max_cap = 65536
    mut buf = u8_buf(max_cap)
    mut total = 0
    while total < max_cap {
        let nr = io_read(fd, buf, total, max_cap - total)
        if nr <= 0 { break }
        total += nr
    }
    let _cl = io_close(fd)
    if total < 44 { return tm_tz_invalid(name) }
    return tz_from_tzif_bytes(name, buf, total)
}

fn tm_path_join(prefix: str, tail: str) -> str {
    let pn = len(prefix)
    let tn = len(tail)
    mut b = u8_buf(pn + tn + 2)
    let _w1 = u8_write_str(b, 0, prefix)
    let _w2 = u8_write_str(b, pn, tail)
    return str_from_u8(b, 0, pn + tn)
}

fn tm_tz_file_ok(path: str) -> int {
    let real_p = io_realpath(path)
    mut target = path
    if len(real_p) > 0 { target = real_p }
    let fd = io_open(target, 0)
    if fd < 0 { return 0 }
    mut hdr = u8_buf(8)
    let nr = io_read(fd, hdr, 0, 4)
    let _cl = io_close(fd)
    if nr != 4 { return 0 }
    if hdr[0] == 84 && hdr[1] == 90 && hdr[2] == 105 && hdr[3] == 102 { return 1 }
    return 0
}

fn tm_zoneinfo_tail(path: str) -> str {
    let n = len(path)
    if n < 10 || n > 512 { return "Local" }
    mut b = u8_buf(520)
    let _w = u8_write_str(b, 0, path)
    let m = 9 // len("zoneinfo/")
    mut i = 0
    while i + m < n {
        if u8_eq(b, i, m, "zoneinfo/") == 1 {
            return str_from_u8(b, i + m, n - (i + m))
        }
        i += 1
    }
    return "Local"
}

fn tm_tz_from_posix_str(name: str, spec: str) -> TimeZone {
    let n = len(spec)
    if n < 4 || n > 128 { return tm_tz_invalid(name) }
    mut src = u8_buf(132)
    let _w = u8_write_str(src, 0, spec)
    mut tt = i64_buf(1)
    mut ttp = u8_buf(1)
    mut uo = i64_buf(1)
    mut id = u8_buf(1)
    mut ao = i64_buf(1)
    mut al = i64_buf(1)
    mut ab = u8_buf(96)
    mut px = i64_buf(20)
    let cur = tm_parse_posix_tz(src, 0, n, ab, 0, px)
    if cur < 0 { return tm_tz_invalid(name) }
    mut m = i64_buf(8)
    m[0] = 1
    m[4] = 1
    m[5] = 2
    return TimeZone {
        name: name,
        trans_times: tt,
        trans_types: ttp,
        tt_utoff: uo,
        tt_isdst: id,
        tt_abbr_off: ao,
        tt_abbr_len: al,
        abbr_buf: ab,
        meta: m,
        posix: px
    }
}

pub fn tz_load(iana_name: str) -> TimeZone {
    let n = len(iana_name)
    if n == 0 || n > 128 { return tm_tz_invalid(iana_name) }
    if iana_name == "UTC" || iana_name == "Etc/UTC" || iana_name == "GMT" || iana_name == "Z" {
        return tz_utc()
    }
    mut check = u8_buf(132)
    let _wc = u8_write_str(check, 0, iana_name)
    if check[0] == 47 || check[0] == 92 { return tm_tz_invalid(iana_name) }
    mut i = 0
    while i < n {
        let ch = check[i]
        if ch == 0 || ch == 92 { return tm_tz_invalid(iana_name) }
        if i + 1 < n && ch == 46 && check[i + 1] == 46 { return tm_tz_invalid(iana_name) }
        i += 1
    }
    let p1 = tm_path_join("/usr/share/zoneinfo/", iana_name)
    mut tz1 = tz_load_file(iana_name, p1)
    if tz_is_valid(tz1) == 1 { return tz1 }
    let p2 = tm_path_join("/var/db/timezone/zoneinfo/", iana_name)
    return tz_load_file(iana_name, p2)
}

pub fn tz_local() -> TimeZone {
    let env_tz = io_env("TZ")
    let en = len(env_tz)
    if en > 0 && en <= 256 {
        mut eb = u8_buf(260)
        let _we = u8_write_str(eb, 0, env_tz)
        mut spec = env_tz
        mut start = 0
        if eb[0] == 58 {
            start = 1
            spec = str_from_u8(eb, 1, en - 1)
        }
        if len(spec) > 0 {
            if eb[start] == 47 {
                mut tz_abs = tz_load_file(tm_zoneinfo_tail(spec), spec)
                if tz_is_valid(tz_abs) == 1 { return tz_abs }
            } else {
                let zp = tm_path_join("/usr/share/zoneinfo/", spec)
                mut tz_rel = tz_load_file(spec, zp)
                if tz_is_valid(tz_rel) == 1 { return tz_rel }
                if spec == "UTC" || spec == "Etc/UTC" || spec == "GMT" || spec == "Z" {
                    return tz_utc()
                }
                return tm_tz_from_posix_str(spec, spec)
            }
        }
    }
    let real_p = io_realpath("/etc/localtime")
    mut target = "/etc/localtime"
    if len(real_p) > 0 { target = real_p }
    let zname = tm_zoneinfo_tail(target)
    return tz_load_file(zname, target)
}

pub fn tz_is_valid(tz: TimeZone) -> int {
    return tz.meta[0]
}

pub fn tz_name(tz: TimeZone) -> str {
    return tz.name
}

// Returns ttinfo index >= 0 for table hit, or -1 if post-transition POSIX applies.
fn tm_lookup_tt_idx(tz: TimeZone, unix_secs: int) -> int {
    let timecnt = tz.meta[1]
    if timecnt == 0 {
        if tz.meta[4] == 1 { return -1 }
        return tz.meta[3]
    }
    if unix_secs < tz.trans_times[0] {
        return tz.meta[3]
    }
    if unix_secs >= tz.trans_times[timecnt - 1] {
        if tz.meta[4] == 1 { return -1 }
        return tz.trans_types[timecnt - 1] & 255
    }
    mut lo = 0
    mut hi = timecnt - 1
    while lo < hi {
        let mid = lo + (hi - lo + 1) / 2
        if tz.trans_times[mid] <= unix_secs {
            lo = mid
        } else {
            hi = mid - 1
        }
    }
    return tz.trans_types[lo] & 255
}

// Writes out_info[0]=utoff, [1]=isdst, [2]=abbr_off, [3]=abbr_len. Returns 0 or -1.
pub fn tz_offset_info_at(tz: TimeZone, unix_secs: int, mut out_info: i64_buf) -> int {
    if tz.meta[0] != 1 { return -1 }
    let kind = tz.meta[5]
    if kind == 0 {
        out_info[0] = 0
        out_info[1] = 0
        out_info[2] = 0
        out_info[3] = 3
        return 0
    }
    if kind == 1 {
        out_info[0] = tz.meta[6]
        out_info[1] = 0
        out_info[2] = 0
        out_info[3] = tz.meta[7]
        return 0
    }

    let tt = tm_lookup_tt_idx(tz, unix_secs)
    if tt < 0 {
        return tm_eval_posix_at(tz.posix, unix_secs, out_info)
    }
    out_info[0] = tz.tt_utoff[tt]
    out_info[1] = tz.tt_isdst[tt] & 255
    out_info[2] = tz.tt_abbr_off[tt]
    out_info[3] = tz.tt_abbr_len[tt]
    return 0
}

pub fn tz_offset_at(tz: TimeZone, unix_secs: int) -> int {
    if tz.meta[0] != 1 { return 0 }
    if tz.meta[5] == 0 { return 0 }
    if tz.meta[5] == 1 { return tz.meta[6] }
    let tt = tm_lookup_tt_idx(tz, unix_secs)
    if tt < 0 {
        if tm_eval_posix_is_dst(tz.posix, unix_secs) == 1 { return tz.posix[4] }
        return tz.posix[0]
    }
    return tz.tt_utoff[tt]
}

pub fn tz_is_dst_at(tz: TimeZone, unix_secs: int) -> int {
    if tz.meta[0] != 1 { return 0 }
    if tz.meta[5] != 2 { return 0 }
    let tt = tm_lookup_tt_idx(tz, unix_secs)
    if tt < 0 {
        return tm_eval_posix_is_dst(tz.posix, unix_secs)
    }
    return tz.tt_isdst[tt] & 255
}

pub fn tz_abbr_copy_at(tz: TimeZone, unix_secs: int, mut dst: u8_buf, off: int) -> int {
    mut info = i64_buf(4)
    if tz_offset_info_at(tz, unix_secs, info) != 0 { return 0 }
    let alen = info[3]
    buf_copy(dst, off, tz.abbr_buf, info[2], alen)
    return alen
}

pub fn tz_abbr_str_at(tz: TimeZone, unix_secs: int) -> str {
    mut info = i64_buf(4)
    if tz_offset_info_at(tz, unix_secs, info) != 0 { return "" }
    return str_from_u8(tz.abbr_buf, info[2], info[3])
}

pub fn dt_in_tz(dt: DateTime, tz: TimeZone) -> DateTime {
    let off = tz_offset_at(tz, dt.unix_secs)
    return DateTime {
        unix_secs: dt.unix_secs,
        nsec: dt.nsec,
        offset_sec: off
    }
}

pub fn dt_now_in_tz(tz: TimeZone) -> DateTime {
    return dt_in_tz(dt_now_utc(), tz)
}

pub fn dt_now_local() -> DateTime {
    return dt_now_in_tz(tz_local())
}

// Converts civil wall-clock time (y,m,d,hh,mm,ss) in `tz` to a `DateTime`.
// `disambig`: 0 = compatible (earlier on fold, advance past gap),
//             1 = later on fold / advance past gap,
//             2 = earlier on fold / shift before gap.
pub fn dt_from_local_in_tz(
    y: int,
    m: int,
    d: int,
    hh: int,
    mm: int,
    ss: int,
    tz: TimeZone,
    disambig: int
) -> DateTime {
    let local_s = tm_days_from_civil(y, m, d) * 86400 + hh * 3600 + mm * 60 + ss
    let off_b = tz_offset_at(tz, local_s - 86400)
    let off_a = tz_offset_at(tz, local_s + 86400)

    let u_b = local_s - off_b
    let act_b = tz_offset_at(tz, u_b)
    let ok_b = act_b == off_b

    let u_a = local_s - off_a
    let act_a = tz_offset_at(tz, u_a)
    let ok_a = act_a == off_a

    if ok_b && ok_a && u_b != u_a {
        mut u_early = u_b
        mut o_early = off_b
        mut u_late = u_a
        mut o_late = off_a
        if u_a < u_b {
            u_early = u_a
            o_early = off_a
            u_late = u_b
            o_late = off_b
        }
        if disambig == 1 {
            return DateTime { unix_secs: u_late, nsec: 0, offset_sec: o_late }
        }
        return DateTime { unix_secs: u_early, nsec: 0, offset_sec: o_early }
    }
    if ok_b {
        return DateTime { unix_secs: u_b, nsec: 0, offset_sec: off_b }
    }
    if ok_a {
        return DateTime { unix_secs: u_a, nsec: 0, offset_sec: off_a }
    }
    if disambig == 2 {
        return DateTime { unix_secs: u_a, nsec: 0, offset_sec: act_a }
    }
    return DateTime { unix_secs: u_b, nsec: 0, offset_sec: act_b }
}

// Formats RFC 9557 IXDTF: e.g. `2026-07-15T08:00:00-04:00[America/New_York]`.
pub fn dt_fmt_rfc9557(
    c: TimeCodec,
    dt: DateTime,
    tz: TimeZone,
    frac_digits: int,
    mut dst: u8_buf,
    off: int
) -> int {
    let z = dt_in_tz(dt, tz)
    mut n = dt_fmt_rfc3339(c, z, frac_digits, dst, off)
    let p = off + n
    dst[p] = 91 // '['
    let zn = u8_write_str(dst, p + 1, tz.name)
    dst[p + 1 + zn] = 93 // ']'
    return n + zn + 2
}

pub fn dt_to_rfc9557_str(c: TimeCodec, dt: DateTime, tz: TimeZone, frac_digits: int) -> str {
    mut b = u8_buf(192)
    let n = dt_fmt_rfc9557(c, dt, tz, frac_digits, b, 0)
    return str_from_u8(b, 0, n)
}

// Parses RFC 9557 IXDTF (RFC 3339 timestamp + optional `[Zone/Name]`).
// Writes out_triple[0..2] and out_tz_span[0]=tz_off, [1]=tz_len (0 if absent).
pub fn dt_parse_rfc9557(
    src: u8_buf,
    off: int,
    n: int,
    mut out_triple: i64_buf,
    mut out_tz_span: i64_buf
) -> int {
    let end = off + n
    mut br = -1
    mut p = off
    while p < end {
        if src[p] == 91 {
            br = p
            break
        }
        p += 1
    }
    if br < 0 {
        out_tz_span[0] = 0
        out_tz_span[1] = 0
        return dt_parse_rfc3339(src, off, n, out_triple)
    }
    if br <= off || src[end - 1] != 93 { return -5 }
    let tz_off = br + 1
    let tz_len = (end - 1) - tz_off
    if tz_len <= 0 { return -5 }
    mut q = tz_off
    while q < end - 1 {
        if src[q] == 91 || src[q] == 93 { return -5 }
        q += 1
    }
    let rc = dt_parse_rfc3339(src, off, br - off, out_triple)
    if rc != 0 { return rc }
    out_tz_span[0] = tz_off
    out_tz_span[1] = tz_len
    return 0
}

pub fn dt_parse_rfc9557_str(s: str, mut out_triple: i64_buf, mut out_tz_span: i64_buf) -> int {
    let n = len(s)
    if n < 20 || n > 192 { return -1 }
    mut b = u8_buf(192)
    let _w = u8_write_str(b, 0, s)
    return dt_parse_rfc9557(b, 0, n, out_triple, out_tz_span)
}

