// time — Zero-Allocation, Nanosecond DateTime, DateOnly, TimeOnly, Duration & Instant in Pure Rush 0.1.0
//
// Features:
//   - `Duration` & monotonic `Instant` (`clock_ns()`)
//   - `DateOnly` with Howard Hinnant O(1) civil<->days math (proleptic Gregorian, negative/pre-1970 & multi-millennia safe)
//   - `TimeOnly` with nanosecond resolution and wrapping arithmetic across midnight
//   - `DateTime` (`unix_secs: int, nsec: int, offset_sec: int`) with nanosecond precision & zero year-2262 overflow
//   - Zero-alloc `TimeCodec` with 16-bit 2-digit LUT (`u8_put_le`) for RFC 3339 / ISO 8601 & RFC 9110 HTTP-date (IMF-fixdate)
//   - Strict zero-alloc parsers (`date_parse_iso`, `time_parse_iso`, `dt_parse_rfc3339`, `dt_parse_http_date`, `dt_parse_rfc9557`)
//   - Full IANA `TimeZone` & UTC support: RFC 8536 TZif v1/v2/v3 parser, POSIX TZ DST rules (both hemispheres, post-2038),
//     host `/etc/localtime` (`tz_local`), O(log N) conversions, DST gap/fold disambiguation, and RFC 9557 `[Zone/Name]`

// ---------------------------------------------------------------------------
// 1. Euclidean Floor Math, `Duration` & Monotonic `Instant`
// ---------------------------------------------------------------------------

fn tm_floor_div(a: int, b: int) -> int {
    mut q = a / b
    if (a ^ b) < 0 && q * b != a { q -= 1 }
    return q
}

fn tm_floor_mod(a: int, b: int) -> int {
    let r = a % b
    if r < 0 { return r + b }
    return r
}

struct Duration {
    ns: int
}

pub fn dur_zero() -> Duration { return Duration { ns: 0 } }
pub fn dur_from_ns(ns: int) -> Duration { return Duration { ns: ns } }
pub fn dur_from_us(us: int) -> Duration { return Duration { ns: us * 1000 } }
pub fn dur_from_ms(ms: int) -> Duration { return Duration { ns: ms * 1000000 } }
pub fn dur_from_secs(s: int) -> Duration { return Duration { ns: s * 1000000000 } }
pub fn dur_from_mins(m: int) -> Duration { return Duration { ns: m * 60000000000 } }
pub fn dur_from_hours(h: int) -> Duration { return Duration { ns: h * 3600000000000 } }
pub fn dur_from_days(d: int) -> Duration { return Duration { ns: d * 86400000000000 } }

pub fn dur_ns(d: Duration) -> int { return d.ns }
pub fn dur_us(d: Duration) -> int { return d.ns / 1000 }
pub fn dur_ms(d: Duration) -> int { return d.ns / 1000000 }
pub fn dur_secs(d: Duration) -> int { return d.ns / 1000000000 }

pub fn dur_abs(d: Duration) -> Duration {
    if d.ns < 0 { return Duration { ns: 0 - d.ns } }
    return Duration { ns: d.ns }
}

pub fn dur_neg(d: Duration) -> Duration { return Duration { ns: 0 - d.ns } }
pub fn dur_add(a: Duration, b: Duration) -> Duration { return Duration { ns: a.ns + b.ns } }
pub fn dur_sub(a: Duration, b: Duration) -> Duration { return Duration { ns: a.ns - b.ns } }
pub fn dur_mul(d: Duration, k: int) -> Duration { return Duration { ns: d.ns * k } }

pub fn dur_cmp(a: Duration, b: Duration) -> int {
    if a.ns < b.ns { return -1 }
    if a.ns > b.ns { return 1 }
    return 0
}

struct Instant {
    mono_ns: int
}

pub fn instant_now() -> Instant { return Instant { mono_ns: clock_ns() } }
pub fn instant_diff(t1: Instant, t0: Instant) -> Duration { return Duration { ns: t1.mono_ns - t0.mono_ns } }
pub fn instant_elapsed(t0: Instant) -> Duration { return Duration { ns: clock_ns() - t0.mono_ns } }
pub fn instant_add(t0: Instant, d: Duration) -> Instant { return Instant { mono_ns: t0.mono_ns + d.ns } }

