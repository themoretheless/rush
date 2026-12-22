// 1. Constants, Methods & Error Codes
// ---------------------------------------------------------------------------

pub fn http_method_get() -> int { return 1 }
pub fn http_method_post() -> int { return 2 }
pub fn http_method_put() -> int { return 3 }
pub fn http_method_delete() -> int { return 4 }
pub fn http_method_head() -> int { return 5 }
pub fn http_method_patch() -> int { return 6 }

pub fn http_ok() -> int { return 0 }
pub fn http_err_dial() -> int { return -101 }
pub fn http_err_write() -> int { return -102 }
pub fn http_err_read() -> int { return -103 }
pub fn http_err_timeout() -> int { return -104 }
pub fn http_err_proto() -> int { return -105 }
pub fn http_err_cap() -> int { return -106 }
pub fn http_err_circuit_open() -> int { return -107 }
pub fn http_err_tls() -> int { return -108 }
pub fn http_err_pool_busy() -> int { return -109 }
pub fn http_err_cancelled() -> int { return -110 }
pub fn http_err_rate_limited() -> int { return -111 }
pub fn http_err_bulkhead() -> int { return -112 }

pub fn http_cancel_none() -> int { return 0 }
pub fn http_cancel_manual() -> int { return 1 }
pub fn http_cancel_timeout() -> int { return 2 }
pub fn http_cancel_byte_budget() -> int { return 3 }
pub fn http_cancel_attempt_budget() -> int { return 4 }

pub fn http_backoff_constant() -> int { return 0 }
pub fn http_backoff_linear() -> int { return 1 }
pub fn http_backoff_exponential() -> int { return 2 }

pub fn http_jitter_none() -> int { return 0 }
pub fn http_jitter_full() -> int { return 1 }
pub fn http_jitter_equal() -> int { return 2 }
pub fn http_jitter_decorrelated() -> int { return 3 }

/// One step of waiting for another fiber. Most answers arrive while the first
/// rounds only yield; a longer wait polls once a millisecond.
fn http_idle_step(spins: int) -> int {
    if spins < 8192 {
        io_sleep(0)
        return spins + 1
    }
    io_sleep(1)
    return spins
}

fn http_jitter_rand(seed: int) -> int {
    mut x = seed
    if x == 0 { x = 88172645463325252 }
    x = x ^ (x << 13)
    x = x ^ (x >> 7)
    x = x ^ (x << 17)
    if x < 0 { x = 0 - x }
    return x
}

pub fn http_compute_retry_delay_ms(
    mode: int,
    jitter: int,
    base_ms: int,
    max_ms: int,
    attempt_idx: int,
    prev_delay_ms: int,
    rand_seed: int
) -> int {
    if base_ms <= 0 { return 0 }
    mut cap = max_ms
    if cap <= 0 { cap = base_ms }

    mut raw = base_ms
    if mode == 1 {
        raw = base_ms * (attempt_idx + 1)
    } else if mode == 2 {
        mut sh = attempt_idx
        if sh > 20 { sh = 20 }
        raw = base_ms << sh
    }
    if raw > cap || raw < 0 { raw = cap }

    let r = http_jitter_rand(rand_seed + attempt_idx * 1000003)
    if jitter == 0 { return raw }
    if jitter == 1 {
        if raw <= 1 { return raw }
        return r % (raw + 1)
    }
    if jitter == 2 {
        let half = raw / 2
        let span = raw - half
        if span <= 0 { return half }
        return half + (r % (span + 1))
    }
    // Decorrelated jitter: random in [base_ms, prev * 3], clamped by max_ms
    mut p = prev_delay_ms
    if p < base_ms { p = base_ms }
    mut hi = p * 3
    if hi > cap { hi = cap }
    if hi <= base_ms { return hi }
    return base_ms + (r % (hi - base_ms + 1))
}

pub fn http_is_idempotent(method: int) -> int {
    if method == 1 || method == 3 || method == 4 || method == 5 || method == 7 || method == 8 { return 1 }
    return 0
}

// ---------------------------------------------------------------------------
// 2. Low-Level NEON / SWAR HTTP Framing & ASCII Helpers
// ---------------------------------------------------------------------------

fn http_write_crlf(mut b: u8_buf, p: int) -> int {
    b[p] = 13
    b[p + 1] = 10
    return p + 2
}

// NEON SIMD scan for "\r\n\r\n" inside buf[start..total]. Returns index of first '\r' or -1.
pub fn http_find_crlfcrlf(buf: u8_buf, start: int, total: int) -> int {
    if total - start < 4 { return -1 }
    mut p = start
    let lim = total - 3
    while p < lim {
        let hit = u8_find_byte(buf, p, lim, 13)
        if hit < 0 { return -1 }
        if u8_le(buf, hit, 4) == 168626701 {
            return hit
        }
        p = hit + 1
    }
    return -1
}

// NEON SIMD scan for "\r\n" inside buf[start..total]. Returns index of '\r' or -1.
fn http_find_crlf(buf: u8_buf, start: int, total: int) -> int {
    if total - start < 2 { return -1 }
    mut p = start
    let lim = total - 1
    while p < lim {
        let hit = u8_find_byte(buf, p, lim, 13)
        if hit < 0 { return -1 }
        if buf[hit + 1] == 10 { return hit }
        p = hit + 1
    }
    return -1
}

// Zero-alloc CRLF / NUL control byte checks for HTTP header/request injection protection.
fn http_has_ctl_buf(buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return 0 }
    let end = off + n
    if u8_find_byte(buf, off, end, 13) >= 0 { return 1 }
    if u8_find_byte(buf, off, end, 10) >= 0 { return 1 }
    if u8_find_byte(buf, off, end, 0) >= 0 { return 1 }
    return 0
}

fn http_has_ctl(s: str) -> int {
    let n = len(s)
    if n <= 0 { return 0 }
    mut found = 0
    region {
        mut b = u8_buf(n + 1)
        let _w = u8_write_str(b, 0, s)
        found = http_has_ctl_buf(b, 0, n)
    }
    return found
}

fn http_has_ctl_or_sp(s: str) -> int {
    let n = len(s)
    if n <= 0 { return 0 }
    mut found = 0
    region {
        mut b = u8_buf(n + 1)
        let _w = u8_write_str(b, 0, s)
        if http_has_ctl_buf(b, 0, n) != 0 || u8_find_byte(b, 0, n, 32) >= 0 || u8_find_byte(b, 0, n, 9) >= 0 {
            found = 1
        }
    }
    return found
}

fn http_ascii_eq_ci_buf(a: u8_buf, aoff: int, alen: int, mut scratch: u8_buf, target: str) -> int {
    let tlen = len(target)
    if alen != tlen { return 0 }
    if u8_eq(a, aoff, alen, target) != 0 { return 1 }
    if tlen > len(scratch) { return 0 }
    mut i = 0
    while i < alen {
        mut c = a[aoff + i]
        if c >= 65 && c <= 90 { c += 32 }
        scratch[i] = c
        i += 1
    }
    return u8_eq(scratch, 0, alen, target)
}

fn http_ascii_contains_ci_buf(a: u8_buf, aoff: int, alen: int, mut scratch: u8_buf, needle: str) -> int {
    let nlen = len(needle)
    if alen < nlen { return 0 }
    if alen > len(scratch) { return 0 }
    mut i = 0
    while i < alen {
        mut c = a[aoff + i]
        if c >= 65 && c <= 90 { c += 32 }
        scratch[i] = c
        i += 1
    }
    if u8_find(scratch, 0, alen, needle) >= 0 { return 1 }
    return 0
}

fn http_parse_uint(buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return -1 }
    mut acc = 0
    mut i = 0
    while i < n {
        let d = buf[off + i] - 48
        if d < 0 || d > 9 { return -1 }
        if acc > 922337203685477580 || (acc == 922337203685477580 && d > 7) { return -1 }
        acc = acc * 10 + d
        i += 1
    }
    return acc
}

fn http_parse_hex_line(buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return -1 }
    mut acc = 0
    mut got = 0
    mut i = 0
    while i < n {
        let c = buf[off + i]
        if c == 59 || c == 32 || c == 9 { break } // chunk extension `;...` or OWS
        mut d = -1
        if c >= 48 && c <= 57 { d = c - 48 }
        else if c >= 65 && c <= 70 { d = c - 55 }
        else if c >= 97 && c <= 102 { d = c - 87 }
        if d < 0 { return -1 }
        if acc > 576460752303423487 { return -1 }
        acc = (acc << 4) + d
        got += 1
        i += 1
    }
    if got == 0 { return -1 }
    return acc
}

fn http_parse_status(buf: u8_buf, limit: int) -> int {
    let sp = u8_find_byte(buf, 0, limit, 32)
    if sp < 0 || sp + 4 > limit { return -1 }
    let d0 = buf[sp + 1] - 48
    let d1 = buf[sp + 2] - 48
    let d2 = buf[sp + 3] - 48
    if d0 < 0 || d0 > 9 || d1 < 0 || d1 > 9 || d2 < 0 || d2 > 9 { return -1 }
    return d0 * 100 + d1 * 10 + d2
}

pub fn http_hash_endpoint(host: str, port: int, is_tls: int) -> int {
    let hlen = len(host)
    mut kb = u8_buf(hlen + 16)
    let nw = u8_write_str(kb, 0, host)
    kb[nw] = 58
    let np = u8_write_int(kb, nw + 1, port)
    let p = nw + 1 + np
    kb[p] = 58
    kb[p + 1] = 48 + (is_tls & 1)
    // Pooled connections are matched by this value alone, so a second endpoint with the same
    // value must be infeasible to construct: 64 bits of SHA-256, not a checksum.
    mut dg = u8_buf(32)
    let _dn = sha256_bytes(kb, 0, p + 2, dg, 0)
    mut h = 0
    mut i = 0
    while i < 8 {
        h = (h << 8) + (dg[i] & 255)
        i += 1
    }
    return h
}


pub fn http_err_status() -> int { return -115 }
pub fn http_err_too_many_redirects() -> int { return -116 }
pub fn http_err_decompress() -> int { return -117 }
pub fn http_err_io() -> int { return -118 }

struct HttpUploadStreamSpec {
    method: int,
    path: str,
    ct: str,
    file_path: str,
    pre: u8_buf,
    pre_len: int,
    post: u8_buf,
    post_len: int
}


fn http_ring_push(mut q: i64_buf, val: int) -> int {
    let tail = q[1]
    let cap = q[2]
    q[3 + (tail % cap)] = val
    q[1] = tail + 1
    return 0
}

fn http_ring_pop(mut q: i64_buf) -> int {
    let head = q[0]
    let tail = q[1]
    if head >= tail { return -1 }
    let cap = q[2]
    let val = q[3 + (head % cap)]
    q[0] = head + 1
    if head + 1 == tail {
        q[0] = 0
        q[1] = 0
    }
    return val
}

fn http_ring_pop_target(mut q: i64_buf, target: int) -> int {
    let head = q[0]
    let tail = q[1]
    let cap = q[2]
    mut i = head
    while i < tail {
        if q[3 + (i % cap)] == target {
            mut j = i
            while j > head {
                q[3 + (j % cap)] = q[3 + ((j - 1) % cap)]
                j -= 1
            }
            q[0] = head + 1
            if head + 1 == tail {
                q[0] = 0
                q[1] = 0
            }
            return 1
        }
        i += 1
    }
    return 0
}

fn http_days_from_civil(y: int, m: int, d: int) -> int {
    mut yr = y
    if m <= 2 { yr -= 1 }
    mut era = yr / 400
    if yr < 0 { era = (yr - 399) / 400 }
    let yoe = yr - era * 400
    mut mo = m
    if m > 2 { mo = m - 3 } else { mo = m + 9 }
    let doy = (153 * mo + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146097 + doe - 719468
}

fn http_date_parse_digits(buf: u8_buf, off: int, digits: int) -> int {
    mut acc = 0
    mut i = 0
    while i < digits {
        let d = buf[off + i] - 48
        if d < 0 || d > 9 { return -1 }
        acc = acc * 10 + d
        i += 1
    }
    return acc
}

fn http_date_month_num(buf: u8_buf, off: int) -> int {
    mut c0 = buf[off] & 255
    mut c1 = buf[off + 1] & 255
    mut c2 = buf[off + 2] & 255
    if c0 >= 65 && c0 <= 90 { c0 += 32 }
    if c1 >= 65 && c1 <= 90 { c1 += 32 }
    if c2 >= 65 && c2 <= 90 { c2 += 32 }
    let k = (c0 << 16) + (c1 << 8) + c2
    if k == 6971758 { return 1 }  // jan
    if k == 6710626 { return 2 }  // feb
    if k == 7168370 { return 3 }  // mar
    if k == 6385778 { return 4 }  // apr
    if k == 7168377 { return 5 }  // may
    if k == 6976878 { return 6 }  // jun
    if k == 6976876 { return 7 }  // jul
    if k == 6387047 { return 8 }  // aug
    if k == 7562608 { return 9 }  // sep
    if k == 7299956 { return 10 } // oct
    if k == 7237494 { return 11 } // nov
    if k == 6579555 { return 12 } // dec
    return -1
}

// Parse RFC 9110 §5.6.7 HTTP-date (IMF-fixdate, RFC 850, asctime) -> Unix epoch ms or -1.
pub fn http_parse_date_ms(buf: u8_buf, off: int, n: int) -> int {
    if n < 20 || off < 0 || off + n > len(buf) { return -1 }
    mut s = off
    mut e = off + n
    while s < e && (buf[s] == 32 || buf[s] == 9) { s += 1 }
    while e > s && (buf[e - 1] == 32 || buf[e - 1] == 9) { e -= 1 }
    if e - s < 20 { return -1 }

    let comma = u8_find_byte(buf, s, e, 44)
    mut day = -1
    mut mon = -1
    mut year = -1
    mut hh = -1
    mut mm = -1
    mut ss = -1

    if comma >= 0 {
        mut p = comma + 1
        while p < e && buf[p] == 32 { p += 1 }
        if p + 18 > e { return -1 }
        day = http_date_parse_digits(buf, p, 2)
        if day < 1 || day > 31 { return -1 }
        let sep = buf[p + 2]
        if sep == 32 {
            // IMF-fixdate: DD Mon YYYY HH:MM:SS GMT
            if p + 20 > e { return -1 }
            mon = http_date_month_num(buf, p + 3)
            if buf[p + 6] != 32 { return -1 }
            year = http_date_parse_digits(buf, p + 7, 4)
            if buf[p + 11] != 32 { return -1 }
            p += 12
        } else if sep == 45 {
            // RFC 850: DD-Mon-YY HH:MM:SS GMT
            mon = http_date_month_num(buf, p + 3)
            if buf[p + 6] != 45 { return -1 }
            let yy = http_date_parse_digits(buf, p + 7, 2)
            if yy < 0 { return -1 }
            if buf[p + 9] == 32 {
                if yy >= 70 { year = 1900 + yy } else { year = 2000 + yy }
                p += 10
            } else {
                year = http_date_parse_digits(buf, p + 7, 4)
                if p + 12 > e || buf[p + 11] != 32 { return -1 }
                p += 12
            }
        } else {
            return -1
        }
        if p + 8 > e { return -1 }
        hh = http_date_parse_digits(buf, p, 2)
        if buf[p + 2] != 58 { return -1 }
        mm = http_date_parse_digits(buf, p + 3, 2)
        if buf[p + 5] != 58 { return -1 }
        ss = http_date_parse_digits(buf, p + 6, 2)
    } else {
        // ANSI C asctime(): Sun Nov  6 08:49:37 1994
        mut p = u8_find_byte(buf, s, e, 32)
        if p < 0 { return -1 }
        while p < e && buf[p] == 32 { p += 1 }
        if p + 16 > e { return -1 }
        mon = http_date_month_num(buf, p)
        p += 3
        while p < e && buf[p] == 32 { p += 1 }
        if p + 10 > e { return -1 }
        if p + 1 < e && buf[p + 1] != 32 {
            day = http_date_parse_digits(buf, p, 2)
            p += 2
        } else {
            day = http_date_parse_digits(buf, p, 1)
            p += 1
        }
        while p < e && buf[p] == 32 { p += 1 }
        if p + 13 > e { return -1 }
        hh = http_date_parse_digits(buf, p, 2)
        if buf[p + 2] != 58 { return -1 }
        mm = http_date_parse_digits(buf, p + 3, 2)
        if buf[p + 5] != 58 { return -1 }
        ss = http_date_parse_digits(buf, p + 6, 2)
        p += 8
        while p < e && buf[p] == 32 { p += 1 }
        if p + 4 > e { return -1 }
        year = http_date_parse_digits(buf, p, 4)
    }

    if year < 1970 || mon < 1 || mon > 12 || day < 1 || day > 31 { return -1 }
    if hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 60 { return -1 }
    let days = http_days_from_civil(year, mon, day)
    return (days * 86400 + hh * 3600 + mm * 60 + ss) * 1000
}

pub fn http_parse_date_str(s: str) -> int {
    let n = len(s)
    if n <= 0 { return -1 }
    mut b = u8_buf(n + 4)
    let _w = u8_write_str(b, 0, s)
    return http_parse_date_ms(b, 0, n)
}

fn http_trim_bounds(b: u8_buf, s: int, e: int, mut out: i64_buf) -> int {
    mut a = s
    mut z = e
    while a < z && (b[a] == 32 || b[a] == 9) { a += 1 }
    while z > a && (b[z - 1] == 32 || b[z - 1] == 9) { z -= 1 }
    out[0] = a
    out[1] = z
    return z - a
}

fn http_lower_write_str(s: str, mut dst: u8_buf, off: int) -> int {
    let n = len(s)
    if n <= 0 { return 0 }
    if off + n > len(dst) { return 0 }
    let _w = u8_write_str(dst, off, s)
    mut i = 0
    while i < n {
        let c = dst[off + i]
        if c >= 65 && c <= 90 { dst[off + i] = c + 32 }
        i += 1
    }
    return n
}

fn http_lower_bytes(src: u8_buf, s_off: int, n: int, mut dst: u8_buf, d_off: int) -> int {
    if n <= 0 { return 0 }
    buf_copy(dst, d_off, src, s_off, n)
    mut i = 0
    while i < n {
        let c = dst[d_off + i]
        if c >= 65 && c <= 90 { dst[d_off + i] = c + 32 }
        i += 1
    }
    return n
}

fn http_slice_eq(a: u8_buf, aoff: int, alen: int, b: u8_buf, boff: int, blen: int) -> int {
    if alen != blen { return 0 }
    mut i = 0
    while i < alen {
        if a[aoff + i] != b[boff + i] { return 0 }
        i += 1
    }
    return 1
}



// ---------------------------------------------------------------------------
// 2a. Delegated Wrappers to `crypto`, `encoding`, and `compress`
// ---------------------------------------------------------------------------

pub fn http_sha256_hex(src: u8_buf, off: int, n: int) -> str { return sha256_hex(src, off, n) }
pub fn http_sha256_str(s: str) -> str { return sha256_str(s) }
pub fn http_md5_hex(src: u8_buf, off: int, n: int) -> str { return md5_hex(src, off, n) }
pub fn http_md5_str(s: str) -> str { return md5_str(s) }
pub fn http_crc32(src: u8_buf, off: int, n: int) -> int { return crc32(src, off, n) }
pub fn http_adler32(src: u8_buf, off: int, n: int) -> int { return adler32(src, off, n) }

pub fn http_base64_encode_into(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    return base64_encode_into(src, off, n, dst, dst_off)
}
pub fn http_base64_encode(s: str) -> str { return base64_encode(s) }
pub fn http_url_encode_into(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    return url_encode_into(src, off, n, dst, dst_off)
}
pub fn http_url_encode(s: str) -> str { return url_encode(s) }
pub fn http_url_decode_into(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    return url_decode_into(src, off, n, dst, dst_off)
}
pub fn http_url_decode(s: str) -> str { return url_decode(s) }

pub fn http_inflate_raw(src: u8_buf, off: int, n: int, mut dst: u8_buf, max_out: int) -> int {
    return inflate_raw(src, off, n, dst, max_out)
}
pub fn http_gzip_decode(src: u8_buf, off: int, n: int, mut dst: u8_buf, max_out: int) -> int {
    return gzip_decode(src, off, n, dst, max_out)
}
pub fn http_deflate_decode(src: u8_buf, off: int, n: int, mut dst: u8_buf, max_out: int) -> int {
    return deflate_decode(src, off, n, dst, max_out)
}
pub fn http_gzip_encode_stored(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    return gzip_encode_stored(src, off, n, dst, dst_off)
}
pub fn http_deflate_raw_encode(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    return deflate_raw_encode(src, off, n, dst, dst_off)
}
pub fn http_gzip_encode(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    return gzip_encode(src, off, n, dst, dst_off)
}
pub fn http_deflate_encode(src: u8_buf, off: int, n: int, mut dst: u8_buf, dst_off: int) -> int {
    return deflate_encode(src, off, n, dst, dst_off)
}
