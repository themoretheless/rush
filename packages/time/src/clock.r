// clock — Deterministic MockClock for unit tests of timeouts, TTL, JWT, and DST transitions

struct MockClock {
    mono_ns: int,
    unix_secs: int,
    nsec: int
}

pub fn mock_clock_new(unix_secs: int, nsec: int) -> MockClock {
    let extra_s = tm_floor_div(nsec, 1000000000)
    let norm_ns = tm_floor_mod(nsec, 1000000000)
    return MockClock {
        mono_ns: 0,
        unix_secs: unix_secs + extra_s,
        nsec: norm_ns
    }
}

pub fn mock_clock_from_dt(dt: DateTime) -> MockClock {
    return mock_clock_new(dt.unix_secs, dt.nsec)
}

// Advances both monotonic time and UTC wall clock by `d`.
pub fn mock_clock_advance(mut c: MockClock, d: Duration) -> int {
    c.mono_ns += d.ns
    let total_ns = c.nsec + tm_floor_mod(d.ns, 1000000000)
    let d_secs = tm_floor_div(d.ns, 1000000000)
    let carry_s = tm_floor_div(total_ns, 1000000000)
    c.unix_secs += d_secs + carry_s
    c.nsec = tm_floor_mod(total_ns, 1000000000)
    return 0
}

pub fn mock_clock_advance_ms(mut c: MockClock, ms: int) -> int {
    return mock_clock_advance(c, dur_from_ms(ms))
}

pub fn mock_clock_advance_secs(mut c: MockClock, secs: int) -> int {
    return mock_clock_advance(c, dur_from_secs(secs))
}

// Moves only the UTC wall clock (simulates NTP adjustment / clock jump without affecting Instant).
pub fn mock_clock_set_utc(mut c: MockClock, unix_secs: int, nsec: int) -> int {
    let extra_s = tm_floor_div(nsec, 1000000000)
    let norm_ns = tm_floor_mod(nsec, 1000000000)
    c.unix_secs = unix_secs + extra_s
    c.nsec = norm_ns
    return 0
}

pub fn mock_clock_instant(c: MockClock) -> Instant {
    return Instant { mono_ns: c.mono_ns }
}

pub fn mock_clock_now_utc(c: MockClock) -> DateTime {
    return DateTime {
        unix_secs: c.unix_secs,
        nsec: c.nsec,
        offset_sec: 0
    }
}

pub fn mock_clock_now_in_tz(c: MockClock, tz: TimeZone) -> DateTime {
    return dt_in_tz(mock_clock_now_utc(c), tz)
}
