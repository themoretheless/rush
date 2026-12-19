// ---------------------------------------------------------------------------
// 2. `DateOnly` — Howard Hinnant O(1) Civil Calendar
// ---------------------------------------------------------------------------

struct DateOnly {
    days: int
}

pub fn date_is_leap_year(y: int) -> int {
    if tm_floor_mod(y, 4) == 0 && (tm_floor_mod(y, 100) != 0 || tm_floor_mod(y, 400) == 0) {
        return 1
    }
    return 0
}

pub fn date_days_in_month(y: int, m: int) -> int {
    if m < 1 || m > 12 { return 0 }
    if m == 2 {
        if date_is_leap_year(y) != 0 { return 29 }
        return 28
    }
    if m == 4 || m == 6 || m == 9 || m == 11 { return 30 }
    return 31
}

fn tm_days_from_civil(y: int, m: int, d: int) -> int {
    mut yr = y
    if m <= 2 { yr -= 1 }
    let era = tm_floor_div(yr, 400)
    let yoe = yr - era * 400
    mut mp = m - 3
    if m <= 2 { mp = m + 9 }
    let doy = (153 * mp + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146097 + doe - 719468
}

// Packs (year, month, day) into a single i64 (0 heap allocations, supports negative years via arithmetic shift).
fn tm_civil_pack(days: int) -> int {
    let z = days + 719468
    let era = tm_floor_div(z, 146097)
    let doe = z - era * 146097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    mut y = yoe + era * 400
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let day = doy - (153 * mp + 2) / 5 + 1
    mut month = mp + 3
    if mp >= 10 { month = mp - 9 }
    if month <= 2 { y += 1 }
    return (y << 16) + (month << 8) + day
}

pub fn date_ymd_into(d: DateOnly, mut out: i64_buf) -> int {
    let packed = tm_civil_pack(d.days)
    out[0] = packed >> 16
    out[1] = (packed >> 8) & 255
    out[2] = packed & 255
    return 0
}

pub fn date_from_epoch_days(days: int) -> DateOnly { return DateOnly { days: days } }

pub fn date_from_ymd(y: int, m: int, d: int) -> DateOnly {
    return DateOnly { days: tm_days_from_civil(y, m, d) }
}

pub fn date_try_from_ymd(y: int, m: int, d: int, mut out_days: i64_buf) -> int {
    let dim = date_days_in_month(y, m)
    if dim <= 0 || d < 1 || d > dim { return -1 }
    out_days[0] = tm_days_from_civil(y, m, d)
    return 0
}

pub fn date_year(d: DateOnly) -> int {
    return tm_civil_pack(d.days) >> 16
}

pub fn date_month(d: DateOnly) -> int {
    return (tm_civil_pack(d.days) >> 8) & 255
}

pub fn date_day(d: DateOnly) -> int {
    return tm_civil_pack(d.days) & 255
}

// ISO 8601 weekday: 1=Monday .. 7=Sunday. (1970-01-01 days=0 is Thursday=4).
pub fn date_weekday(d: DateOnly) -> int {
    return tm_floor_mod(d.days + 3, 7) + 1
}

pub fn date_day_of_year(d: DateOnly) -> int {
    let y = tm_civil_pack(d.days) >> 16
    let jan1 = tm_days_from_civil(y, 1, 1)
    return d.days - jan1 + 1
}

pub fn date_add_days(d: DateOnly, n: int) -> DateOnly { return DateOnly { days: d.days + n } }
pub fn date_diff_days(a: DateOnly, b: DateOnly) -> int { return a.days - b.days }

pub fn date_add_months(d: DateOnly, months: int) -> DateOnly {
    let packed = tm_civil_pack(d.days)
    let total_m = (packed >> 16) * 12 + (((packed >> 8) & 255) - 1) + months
    let ny = tm_floor_div(total_m, 12)
    let nm = tm_floor_mod(total_m, 12) + 1
    let max_d = date_days_in_month(ny, nm)
    mut nd = packed & 255
    if nd > max_d { nd = max_d }
    return DateOnly { days: tm_days_from_civil(ny, nm, nd) }
}

pub fn date_add_years(d: DateOnly, years: int) -> DateOnly {
    return date_add_months(d, years * 12)
}

pub fn date_cmp(a: DateOnly, b: DateOnly) -> int {
    if a.days < b.days { return -1 }
    if a.days > b.days { return 1 }
    return 0
}

// ---------------------------------------------------------------------------
// 3. `TimeOnly` — Nanosecond Time-of-Day (`0 .. 86_399_999_999_999`)
// ---------------------------------------------------------------------------

struct TimeOnly {
    ns_of_day: int
}

pub fn time_from_ns_of_day(ns: int) -> TimeOnly {
    return TimeOnly { ns_of_day: tm_floor_mod(ns, 86400000000000) }
}

pub fn time_from_hms(h: int, m: int, s: int) -> TimeOnly {
    let total = (h * 3600 + m * 60 + s) * 1000000000
    return TimeOnly { ns_of_day: tm_floor_mod(total, 86400000000000) }
}

pub fn time_from_hms_ns(h: int, m: int, s: int, ns: int) -> TimeOnly {
    let total = (h * 3600 + m * 60 + s) * 1000000000 + ns
    return TimeOnly { ns_of_day: tm_floor_mod(total, 86400000000000) }
}

pub fn time_try_from_hms_ns(h: int, m: int, s: int, ns: int, mut out_ns: i64_buf) -> int {
    if h < 0 || h > 23 || m < 0 || m > 59 || s < 0 || s > 59 || ns < 0 || ns > 999999999 {
        return -1
    }
    out_ns[0] = (h * 3600 + m * 60 + s) * 1000000000 + ns
    return 0
}

pub fn time_hour(t: TimeOnly) -> int { return t.ns_of_day / 3600000000000 }
pub fn time_minute(t: TimeOnly) -> int { return (t.ns_of_day / 60000000000) % 60 }
pub fn time_second(t: TimeOnly) -> int { return (t.ns_of_day / 1000000000) % 60 }
pub fn time_millisecond(t: TimeOnly) -> int { return (t.ns_of_day / 1000000) % 1000 }
pub fn time_microsecond(t: TimeOnly) -> int { return (t.ns_of_day / 1000) % 1000 }
pub fn time_nanosecond(t: TimeOnly) -> int { return t.ns_of_day % 1000000000 }

pub fn time_add_duration(t: TimeOnly, d: Duration) -> TimeOnly {
    return TimeOnly { ns_of_day: tm_floor_mod(t.ns_of_day + d.ns, 86400000000000) }
}

pub fn time_diff(a: TimeOnly, b: TimeOnly) -> Duration {
    return Duration { ns: a.ns_of_day - b.ns_of_day }
}

pub fn time_cmp(a: TimeOnly, b: TimeOnly) -> int {
    if a.ns_of_day < b.ns_of_day { return -1 }
    if a.ns_of_day > b.ns_of_day { return 1 }
    return 0
}

// ---------------------------------------------------------------------------
// 4. `DateTime` — UTC + Offset, Nanosecond Precision, Multi-Millennia Safe
// ---------------------------------------------------------------------------

struct DateTime {
    unix_secs: int,
    nsec: int,
    offset_sec: int
}

fn dt_normalize(unix_secs: int, nsec: int, offset_sec: int) -> DateTime {
    let extra_s = tm_floor_div(nsec, 1000000000)
    let norm_ns = tm_floor_mod(nsec, 1000000000)
    return DateTime {
        unix_secs: unix_secs + extra_s,
        nsec: norm_ns,
        offset_sec: offset_sec
    }
}

pub fn dt_now_utc() -> DateTime {
    let ms = io_now_ms()
    return DateTime {
        unix_secs: tm_floor_div(ms, 1000),
        nsec: tm_floor_mod(ms, 1000) * 1000000,
        offset_sec: 0
    }
}

pub fn dt_now_offset(offset_sec: int) -> DateTime {
    let ms = io_now_ms()
    return DateTime {
        unix_secs: tm_floor_div(ms, 1000),
        nsec: tm_floor_mod(ms, 1000) * 1000000,
        offset_sec: offset_sec
    }
}

pub fn dt_from_unix_secs(s: int) -> DateTime {
    return DateTime { unix_secs: s, nsec: 0, offset_sec: 0 }
}

pub fn dt_from_unix_ms(ms: int) -> DateTime {
    return DateTime {
        unix_secs: tm_floor_div(ms, 1000),
        nsec: tm_floor_mod(ms, 1000) * 1000000,
        offset_sec: 0
    }
}

pub fn dt_from_unix_ns(ns: int) -> DateTime {
    return DateTime {
        unix_secs: tm_floor_div(ns, 1000000000),
        nsec: tm_floor_mod(ns, 1000000000),
        offset_sec: 0
    }
}

pub fn dt_from_triple(t: i64_buf) -> DateTime {
    return dt_normalize(t[0], t[1], t[2])
}

pub fn dt_from_date_time(d: DateOnly, t: TimeOnly, offset_sec: int) -> DateTime {
    let local_s = d.days * 86400 + t.ns_of_day / 1000000000
    let ns = t.ns_of_day % 1000000000
    return DateTime {
        unix_secs: local_s - offset_sec,
        nsec: ns,
        offset_sec: offset_sec
    }
}

pub fn dt_from_parts(y: int, m: int, d: int, hh: int, mm: int, ss: int, ns: int, offset_sec: int) -> DateTime {
    let days = tm_days_from_civil(y, m, d)
    let local_s = days * 86400 + hh * 3600 + mm * 60 + ss
    return dt_normalize(local_s - offset_sec, ns, offset_sec)
}

pub fn dt_try_from_ymd_hms(
    y: int,
    m: int,
    d: int,
    hh: int,
    mm: int,
    ss: int,
    offset_sec: int,
    mut out_triple: i64_buf
) -> int {
    let dim = date_days_in_month(y, m)
    if dim <= 0 || d < 1 || d > dim { return -1 }
    if hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59 { return -2 }
    if offset_sec < -86399 || offset_sec > 86399 { return -3 }
    let days = tm_days_from_civil(y, m, d)
    let local_s = days * 86400 + hh * 3600 + mm * 60 + ss
    out_triple[0] = local_s - offset_sec
    out_triple[1] = 0
    out_triple[2] = offset_sec
    return 0
}

pub fn dt_to_utc(dt: DateTime) -> DateTime {
    return DateTime { unix_secs: dt.unix_secs, nsec: dt.nsec, offset_sec: 0 }
}

pub fn dt_with_offset(dt: DateTime, offset_sec: int) -> DateTime {
    return DateTime { unix_secs: dt.unix_secs, nsec: dt.nsec, offset_sec: offset_sec }
}

pub fn dt_date(dt: DateTime) -> DateOnly {
    let local_s = dt.unix_secs + dt.offset_sec
    return DateOnly { days: tm_floor_div(local_s, 86400) }
}

pub fn dt_time(dt: DateTime) -> TimeOnly {
    let local_s = dt.unix_secs + dt.offset_sec
    let sod = tm_floor_mod(local_s, 86400)
    return TimeOnly { ns_of_day: sod * 1000000000 + dt.nsec }
}

// Writes local calendar components into out[0..8]:
// [0]=year, [1]=month, [2]=day, [3]=hour, [4]=min, [5]=sec, [6]=nsec, [7]=offset_sec, [8]=weekday(1..7)
pub fn dt_parts_into(dt: DateTime, mut out: i64_buf) -> int {
    let local_s = dt.unix_secs + dt.offset_sec
    let days = tm_floor_div(local_s, 86400)
    let sod = tm_floor_mod(local_s, 86400)
    let _rc = date_ymd_into(DateOnly { days: days }, out)
    out[3] = sod / 3600
    out[4] = (sod / 60) % 60
    out[5] = sod % 60
    out[6] = dt.nsec
    out[7] = dt.offset_sec
    out[8] = tm_floor_mod(days + 3, 7) + 1
    return 0
}

pub fn dt_unix_secs(dt: DateTime) -> int { return dt.unix_secs }
pub fn dt_unix_ms(dt: DateTime) -> int { return dt.unix_secs * 1000 + dt.nsec / 1000000 }
pub fn dt_unix_ns(dt: DateTime) -> int { return dt.unix_secs * 1000000000 + dt.nsec }

pub fn dt_add(dt: DateTime, d: Duration) -> DateTime {
    let ds = tm_floor_div(d.ns, 1000000000)
    let dns = tm_floor_mod(d.ns, 1000000000)
    return dt_normalize(dt.unix_secs + ds, dt.nsec + dns, dt.offset_sec)
}

pub fn dt_sub(dt: DateTime, d: Duration) -> DateTime {
    return dt_add(dt, Duration { ns: 0 - d.ns })
}

pub fn dt_diff(a: DateTime, b: DateTime) -> Duration {
    return Duration { ns: (a.unix_secs - b.unix_secs) * 1000000000 + (a.nsec - b.nsec) }
}

pub fn dt_cmp(a: DateTime, b: DateTime) -> int {
    if a.unix_secs < b.unix_secs { return -1 }
    if a.unix_secs > b.unix_secs { return 1 }
    if a.nsec < b.nsec { return -1 }
    if a.nsec > b.nsec { return 1 }
    return 0
}

pub fn dt_eq_instant(a: DateTime, b: DateTime) -> int {
    if a.unix_secs == b.unix_secs && a.nsec == b.nsec { return 1 }
    return 0
}

pub fn dt_truncate_sec(dt: DateTime) -> DateTime {
    return DateTime { unix_secs: dt.unix_secs, nsec: 0, offset_sec: dt.offset_sec }
}

pub fn dt_truncate_min(dt: DateTime) -> DateTime {
    let local_s = dt.unix_secs + dt.offset_sec
    let trunc_l = local_s - tm_floor_mod(local_s, 60)
    return DateTime { unix_secs: trunc_l - dt.offset_sec, nsec: 0, offset_sec: dt.offset_sec }
}

pub fn dt_truncate_hour(dt: DateTime) -> DateTime {
    let local_s = dt.unix_secs + dt.offset_sec
    let trunc_l = local_s - tm_floor_mod(local_s, 3600)
    return DateTime { unix_secs: trunc_l - dt.offset_sec, nsec: 0, offset_sec: dt.offset_sec }
}

pub fn dt_start_of_day(dt: DateTime) -> DateTime {
    let local_s = dt.unix_secs + dt.offset_sec
    let trunc_l = local_s - tm_floor_mod(local_s, 86400)
    return DateTime { unix_secs: trunc_l - dt.offset_sec, nsec: 0, offset_sec: dt.offset_sec }
}

