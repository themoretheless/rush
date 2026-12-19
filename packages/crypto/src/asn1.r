// Strict ASN.1 DER Reader & Writer (Pure Rush)

struct Asn1Tlv {
    tag: int,
    hdr_off: int,
    val_off: int,
    val_len: int,
    next_off: int,
    ok: int,
}

struct Asn1Buf {
    data: u8_buf,
    len: int,
    cap: int,
}

pub fn asn1_read_tlv(buf: u8_buf, off: int, end: int) -> Asn1Tlv {
    if off < 0 || off + 2 > end || end > len(buf) {
        return Asn1Tlv { tag: 0, hdr_off: off, val_off: 0, val_len: 0, next_off: off, ok: 0 }
    }
    let tag = buf[off] & 255
    let l0 = buf[off + 1] & 255
    mut pos = off + 2
    mut vlen = 0
    if l0 < 128 {
        vlen = l0
    } else if l0 == 128 {
        // Indefinite length is forbidden in DER
        return Asn1Tlv { tag: tag, hdr_off: off, val_off: 0, val_len: 0, next_off: off, ok: 0 }
    } else {
        let nb = l0 & 127
        if nb > 4 || pos + nb > end {
            return Asn1Tlv { tag: tag, hdr_off: off, val_off: 0, val_len: 0, next_off: off, ok: 0 }
        }
        // Reject non-minimal DER length encoding
        if (buf[pos] & 255) == 0 {
            return Asn1Tlv { tag: tag, hdr_off: off, val_off: 0, val_len: 0, next_off: off, ok: 0 }
        }
        mut i = 0
        while i < nb {
            vlen = (vlen << 8) + (buf[pos + i] & 255)
            i += 1
        }
        pos += nb
        if vlen < 128 {
            return Asn1Tlv { tag: tag, hdr_off: off, val_off: 0, val_len: 0, next_off: off, ok: 0 }
        }
    }
    if pos + vlen > end || vlen < 0 {
        return Asn1Tlv { tag: tag, hdr_off: off, val_off: 0, val_len: 0, next_off: off, ok: 0 }
    }
    return Asn1Tlv { tag: tag, hdr_off: off, val_off: pos, val_len: vlen, next_off: pos + vlen, ok: 1 }
}

pub fn asn1_oid_to_str(buf: u8_buf, off: int, n: int) -> str {
    if n <= 0 || off < 0 || off > len(buf) || n > len(buf) - off { return "" }
    mut out = u8_buf(n * 4 + 16)
    let first = buf[off] & 255
    if (first & 128) != 0 { return "" }
    mut arc0 = 0
    mut arc1 = 0
    if first < 40 { arc0 = 0; arc1 = first }
    else if first < 80 { arc0 = 1; arc1 = first - 40 }
    else { arc0 = 2; arc1 = first - 80 }
    mut p = u8_write_int(out, 0, arc0)
    out[p] = 46; p += 1
    p += u8_write_int(out, p, arc1)

    mut i = 1
    while i < n {
        mut val = 0
        mut cont = 1
        mut first_byte = 1
        while cont != 0 {
            if i >= n { return "" }
            let bv = buf[off + i] & 255
            if first_byte != 0 && bv == 128 { return "" }
            first_byte = 0
            i += 1
            if val > 72057594037927935 { return "" }
            val = (val << 7) + (bv & 127)
            if (bv & 128) == 0 { cont = 0 }
        }
        out[p] = 46; p += 1
        p += u8_write_int(out, p, val)
    }
    return str_from_u8(out, 0, p)
}

pub fn asn1_oid_eq(buf: u8_buf, off: int, n: int, want: str) -> int {
    let got = asn1_oid_to_str(buf, off, n)
    if len(got) == 0 || len(got) != len(want) { return 0 }
    return ct_eq_str(got, want)
}

fn asn1_dec2(buf: u8_buf, off: int) -> int {
    let d0 = (buf[off] & 255) - 48
    let d1 = (buf[off + 1] & 255) - 48
    if d0 < 0 || d0 > 9 || d1 < 0 || d1 > 9 { return -1 }
    return d0 * 10 + d1
}

// Howard Hinnant days_from_civil: UTC date -> Unix epoch seconds (0 on invalid date)
fn asn1_civil_to_unix(y: int, m: int, d: int, hh: int, mm: int, ss: int) -> int {
    if m < 1 || m > 12 || d < 1 || d > 31 || hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59 {
        return -1
    }
    mut yr = y
    if m <= 2 { yr -= 1 }
    mut era = 0
    if yr >= 0 { era = yr / 400 } else { era = (yr - 399) / 400 }
    let yoe = yr - era * 400
    mut mp = 0
    if m > 2 { mp = m - 3 } else { mp = m + 9 }
    let doy = (153 * mp + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    let days = era * 146097 + doe - 719468
    return days * 86400 + hh * 3600 + mm * 60 + ss
}

// Inverse civil_from_days: Unix epoch seconds -> [year, month, day, hour, min, sec]
fn asn1_unix_to_civil(ts: int, mut out6: i64_buf) {
    mut days = 0
    mut sod = ts % 86400
    if sod < 0 { sod += 86400; days = (ts - sod) / 86400 } else { days = ts / 86400 }
    let hh = sod / 3600
    let mm = (sod % 3600) / 60
    let ss = sod % 60
    let z = days + 719468
    mut era = 0
    if z >= 0 { era = z / 146097 } else { era = (z - 146096) / 146097 }
    let doe = z - era * 146097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let y = yoe + era * 400
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let d = doy - (153 * mp + 2) / 5 + 1
    mut m = 0
    if mp < 10 { m = mp + 3 } else { m = mp - 9 }
    mut yr = y
    if m <= 2 { yr += 1 }
    out6[0] = yr; out6[1] = m; out6[2] = d
    out6[3] = hh; out6[4] = mm; out6[5] = ss
    return 0
}

// Parses DER UTCTime (tag 0x17) or GeneralizedTime (tag 0x18) into Unix seconds.
pub fn asn1_parse_time(tag: int, buf: u8_buf, off: int, n: int) -> int {
    if off < 0 || n <= 0 || off > len(buf) || n > len(buf) - off { return -1 }
    if tag == 23 && n == 13 && (buf[off + 12] & 255) == 90 {
        let yy = asn1_dec2(buf, off)
        let mo = asn1_dec2(buf, off + 2)
        let da = asn1_dec2(buf, off + 4)
        let hh = asn1_dec2(buf, off + 6)
        let mi = asn1_dec2(buf, off + 8)
        let se = asn1_dec2(buf, off + 10)
        if yy < 0 { return -1 }
        mut yr = 2000 + yy
        if yy >= 50 { yr = 1900 + yy }
        return asn1_civil_to_unix(yr, mo, da, hh, mi, se)
    }
    if tag == 24 && n == 15 && (buf[off + 14] & 255) == 90 {
        let c = asn1_dec2(buf, off)
        let yy = asn1_dec2(buf, off + 2)
        let mo = asn1_dec2(buf, off + 4)
        let da = asn1_dec2(buf, off + 6)
        let hh = asn1_dec2(buf, off + 8)
        let mi = asn1_dec2(buf, off + 10)
        let se = asn1_dec2(buf, off + 12)
        if c < 0 || yy < 0 { return -1 }
        return asn1_civil_to_unix(c * 100 + yy, mo, da, hh, mi, se)
    }
    return -1
}

// ============================================================================
// DER Writer
// ============================================================================

pub fn asn1_buf_new(cap0: int) -> Asn1Buf {
    mut cap = cap0
    if cap < 64 { cap = 64 }
    return Asn1Buf { data: u8_buf(cap), len: 0, cap: cap }
}

fn asn1_grow(mut b: Asn1Buf, need: int) {
    let want = b.len + need
    if want <= b.cap { return 0 }
    mut nc = b.cap
    if nc < 64 { nc = 64 }
    while nc < want { nc = nc * 2 }
    mut nd = u8_buf(nc)
    if b.len > 0 { buf_copy(nd, 0, b.data, 0, b.len) }
    b.data = nd
    b.cap = nc
    return 0
}

pub fn asn1_write_raw_byte(mut b: Asn1Buf, v: int) {
    asn1_grow(b, 1)
    b.data[b.len] = v & 255
    b.len += 1
    return 0
}

pub fn asn1_write_raw(mut b: Asn1Buf, src: u8_buf, off: int, n: int) {
    if n <= 0 { return 0 }
    asn1_grow(b, n)
    buf_copy(b.data, b.len, src, off, n)
    b.len += n
    return 0
}

fn asn1_write_len(mut b: Asn1Buf, n: int) {
    if n < 128 {
        asn1_write_raw_byte(b, n)
    } else if n < 256 {
        asn1_write_raw_byte(b, 129)
        asn1_write_raw_byte(b, n)
    } else if n < 65536 {
        asn1_write_raw_byte(b, 130)
        asn1_write_raw_byte(b, (n >> 8) & 255)
        asn1_write_raw_byte(b, n & 255)
    } else {
        asn1_write_raw_byte(b, 131)
        asn1_write_raw_byte(b, (n >> 16) & 255)
        asn1_write_raw_byte(b, (n >> 8) & 255)
        asn1_write_raw_byte(b, n & 255)
    }
    return 0
}

pub fn asn1_write_tlv(mut b: Asn1Buf, tag: int, val: u8_buf, off: int, n: int) {
    asn1_write_raw_byte(b, tag)
    asn1_write_len(b, n)
    if n > 0 { asn1_write_raw(b, val, off, n) }
    return 0
}

pub fn asn1_write_seq(mut b: Asn1Buf, inner: Asn1Buf) {
    return asn1_write_tlv(b, 48, inner.data, 0, inner.len)
}

pub fn asn1_write_set(mut b: Asn1Buf, inner: Asn1Buf) {
    return asn1_write_tlv(b, 49, inner.data, 0, inner.len)
}

pub fn asn1_write_ctx(mut b: Asn1Buf, num: int, constructed: int, inner: Asn1Buf) {
    mut tag = 128 + (num & 31)
    if constructed != 0 { tag += 32 }
    return asn1_write_tlv(b, tag, inner.data, 0, inner.len)
}

pub fn asn1_write_bool(mut b: Asn1Buf, v: int) {
    asn1_write_raw_byte(b, 1)
    asn1_write_raw_byte(b, 1)
    if v != 0 { asn1_write_raw_byte(b, 255) } else { asn1_write_raw_byte(b, 0) }
    return 0
}

pub fn asn1_write_null(mut b: Asn1Buf) {
    asn1_write_raw_byte(b, 5)
    asn1_write_raw_byte(b, 0)
    return 0
}

// Writes minimal positive DER INTEGER from big-endian unsigned bytes.
pub fn asn1_write_int_bytes(mut b: Asn1Buf, val: u8_buf, off: int, n: int) {
    mut s = off
    mut e = off + n
    while s + 1 < e && (val[s] & 255) == 0 { s += 1 }
    mut vlen = e - s
    mut need_pad = 0
    if vlen == 0 {
        asn1_write_raw_byte(b, 2); asn1_write_raw_byte(b, 1); asn1_write_raw_byte(b, 0)
        return 0
    }
    if ((val[s] & 255) & 128) != 0 { need_pad = 1 }
    asn1_write_raw_byte(b, 2)
    asn1_write_len(b, vlen + need_pad)
    if need_pad != 0 { asn1_write_raw_byte(b, 0) }
    asn1_write_raw(b, val, s, vlen)
    return 0
}

pub fn asn1_write_int_i64(mut b: Asn1Buf, v: int) {
    mut tmp = u8_buf(8)
    mut i = 0
    while i < 8 {
        tmp[7 - i] = (v >> (i * 8)) & 255
        i += 1
    }
    return asn1_write_int_bytes(b, tmp, 0, 8)
}

pub fn asn1_write_bit_string(mut b: Asn1Buf, val: u8_buf, off: int, n: int) {
    asn1_write_raw_byte(b, 3)
    asn1_write_len(b, n + 1)
    asn1_write_raw_byte(b, 0) // 0 unused bits
    if n > 0 { asn1_write_raw(b, val, off, n) }
    return 0
}

pub fn asn1_write_octet_string(mut b: Asn1Buf, val: u8_buf, off: int, n: int) {
    return asn1_write_tlv(b, 4, val, off, n)
}

pub fn asn1_write_utf8(mut b: Asn1Buf, s: str) {
    let n = len(s)
    mut tmp = u8_buf(n + 4)
    if n > 0 { u8_write_str(tmp, 0, s) }
    return asn1_write_tlv(b, 12, tmp, 0, n)
}

pub fn asn1_write_printable(mut b: Asn1Buf, s: str) {
    let n = len(s)
    mut tmp = u8_buf(n + 4)
    if n > 0 { u8_write_str(tmp, 0, s) }
    return asn1_write_tlv(b, 19, tmp, 0, n)
}

pub fn asn1_write_ia5(mut b: Asn1Buf, s: str) {
    let n = len(s)
    mut tmp = u8_buf(n + 4)
    if n > 0 { u8_write_str(tmp, 0, s) }
    return asn1_write_tlv(b, 22, tmp, 0, n)
}

pub fn asn1_write_oid_bytes(mut b: Asn1Buf, oid_bytes: u8_buf, n: int) {
    return asn1_write_tlv(b, 6, oid_bytes, 0, n)
}

fn asn1_put_dec2(mut out: u8_buf, off: int, v: int) {
    out[off] = 48 + ((v / 10) % 10)
    out[off + 1] = 48 + (v % 10)
    return 0
}

// Writes UTCTime for 1950..2049, GeneralizedTime for >= 2050.
pub fn asn1_write_time(mut b: Asn1Buf, unix_secs: int) {
    mut c = i64_buf(6)
    asn1_unix_to_civil(unix_secs, c)
    let yr = c[0]
    if yr >= 1950 && yr <= 2049 {
        mut out = u8_buf(13)
        asn1_put_dec2(out, 0, yr % 100)
        asn1_put_dec2(out, 2, c[1])
        asn1_put_dec2(out, 4, c[2])
        asn1_put_dec2(out, 6, c[3])
        asn1_put_dec2(out, 8, c[4])
        asn1_put_dec2(out, 10, c[5])
        out[12] = 90 // 'Z'
        return asn1_write_tlv(b, 23, out, 0, 13)
    }
    mut out = u8_buf(15)
    asn1_put_dec2(out, 0, yr / 100)
    asn1_put_dec2(out, 2, yr % 100)
    asn1_put_dec2(out, 4, c[1])
    asn1_put_dec2(out, 6, c[2])
    asn1_put_dec2(out, 8, c[3])
    asn1_put_dec2(out, 10, c[4])
    asn1_put_dec2(out, 12, c[5])
    out[14] = 90
    return asn1_write_tlv(b, 24, out, 0, 15)
}
