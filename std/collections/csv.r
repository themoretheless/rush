
// ===========================================================================
// RFC 4180 CSV Escaper & Line Parser (#272)
// ===========================================================================

/// Escapes `s` per RFC 4180 (quotes and doubles `"` iff `,`, `"`, LF, or CR present).
pub fn csv_escape_field(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut need_q = 0
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c == 44 || c == 34 || c == 10 || c == 13 { need_q = 1; break }
        i += 1
    }
    if need_q == 0 { return s }
    mut bb = bytes_buf_with_cap(n + 4)
    bytes_buf_push_u8(bb, 34)
    i = 0
    while i < n {
        let c = b[i] & 255
        if c == 34 {
            bytes_buf_push_u8(bb, 34)
            bytes_buf_push_u8(bb, 34)
        } else {
            bytes_buf_push_u8(bb, c)
        }
        i += 1
    }
    bytes_buf_push_u8(bb, 34)
    return bytes_buf_to_str(bb)
}

/// Counts fields in a single RFC 4180 CSV record line (quote-aware).
pub fn csv_field_count(line: str) -> int {
    let n = len(line)
    if n == 0 { return 1 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, line)
    mut cnt = 1
    mut in_q = 0
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if in_q != 0 {
            if c == 34 {
                if i + 1 < n && (b[i + 1] & 255) == 34 { i += 1 }
                else { in_q = 0 }
            }
        } else {
            if c == 34 { in_q = 1 }
            else if c == 44 { cnt += 1 }
        }
        i += 1
    }
    return cnt
}

// Reads one field of `b` from `i` and returns the position of the comma after it
// or `n`. Its text goes to `out` when `keep` is 1.
fn _csv_field(b: u8_buf, n: int, start: int, mut out: BytesBuf, keep: int) -> int {
    mut i = start
    if i < n && (b[i] & 255) == 34 {
        i += 1
        while i < n {
            let c = b[i] & 255
            if c == 34 {
                if i + 1 >= n || (b[i + 1] & 255) != 34 { i += 1; break }
                i += 1
            }
            if keep != 0 { bytes_buf_push_u8(out, c) }
            i += 1
        }
        while i < n && (b[i] & 255) != 44 { i += 1 }
        return i
    }
    while i < n && (b[i] & 255) != 44 {
        if keep != 0 { bytes_buf_push_u8(out, b[i] & 255) }
        i += 1
    }
    return i
}

/// Extracts the 0-based `idx`-th field from an RFC 4180 CSV line (unquoting `""` -> `"`).
/// To read all fields use `csv_fields`, which scans the line once.
pub fn csv_get_field(line: str, idx: int) -> str {
    if idx < 0 { return "" }
    let n = len(line)
    mut b = u8_buf(n + 1)
    if n > 0 { u8_write_str(b, 0, line) }
    mut out = bytes_buf_new()
    mut i = 0
    for k in 0..idx {
        i = _csv_field(b, n, i, out, 0) + 1
        if i > n { return "" }
    }
    _csv_field(b, n, i, out, 1)
    return bytes_buf_to_str(out)
}

/// Splits an RFC 4180 CSV line into all its fields in one pass (unquoting `""` -> `"`).
pub fn csv_fields(line: str) -> Vec<str> {
    let n = len(line)
    mut b = u8_buf(n + 1)
    if n > 0 { u8_write_str(b, 0, line) }
    mut fields = vec_new("")
    mut out = bytes_buf_new()
    mut i = 0
    while i <= n {
        out.len = 0
        i = _csv_field(b, n, i, out, 1) + 1
        fields.push(bytes_buf_to_str(out))
    }
    return fields
}
