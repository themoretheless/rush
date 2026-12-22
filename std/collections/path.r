
// ===========================================================================
// POSIX Path Manipulation (#269)
// ===========================================================================

/// Returns `1` if `p` starts with `'/'`.
pub fn path_is_abs(p: str) -> int {
    let n = len(p)
    if n == 0 { return 0 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, p)
    if b[0] == 47 { return 1 }
    return 0
}

/// Joins two path segments without duplicating `'/'`.
pub fn path_join(a: str, b: str) -> str {
    let na = len(a)
    let nb = len(b)
    if nb == 0 { return a }
    if na == 0 || path_is_abs(b) != 0 { return b }
    mut ba = u8_buf(na)
    u8_write_str(ba, 0, a)
    mut bb = bytes_buf_with_cap(na + nb + 1)
    bytes_buf_push_str(bb, a)
    if ba[na - 1] != 47 {
        bytes_buf_push_u8(bb, 47)
    }
    bytes_buf_push_str(bb, b)
    return bytes_buf_to_str(bb)
}

/// Returns parent directory of `p` (`"/"` for root, `"."` if no `'/'`).
pub fn path_dirname(p: str) -> str {
    let n = len(p)
    if n == 0 { return "." }
    mut b = u8_buf(n)
    u8_write_str(b, 0, p)
    mut end = n
    while end > 1 && b[end - 1] == 47 { end -= 1 }
    if end == 1 && b[0] == 47 { return "/" }
    mut s = end - 1
    while s >= 0 && b[s] != 47 { s -= 1 }
    if s < 0 { return "." }
    while s > 1 && b[s - 1] == 47 { s -= 1 }
    if s == 0 { return "/" }
    return str_from_u8(b, 0, s)
}

/// Returns final path component of `p` (`"/"` for root).
pub fn path_basename(p: str) -> str {
    let n = len(p)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, p)
    mut end = n
    while end > 1 && b[end - 1] == 47 { end -= 1 }
    if end == 1 && b[0] == 47 { return "/" }
    mut s = end - 1
    while s >= 0 && b[s] != 47 { s -= 1 }
    return str_from_u8(b, s + 1, end - (s + 1))
}

/// Returns extension after the last `'.'` in the basename (ignoring leading dot).
pub fn path_extension(p: str) -> str {
    let base = path_basename(p)
    let n = len(base)
    if n <= 1 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, base)
    mut i = n - 1
    while i > 0 {
        if b[i] == 46 {
            if i == n - 1 { return "" }
            return str_from_u8(b, i + 1, n - (i + 1))
        }
        i -= 1
    }
    return ""
}

/// Returns basename without its final `.ext` suffix (preserving leading dot).
pub fn path_stem(p: str) -> str {
    let base = path_basename(p)
    let n = len(base)
    if n <= 1 { return base }
    mut b = u8_buf(n)
    u8_write_str(b, 0, base)
    mut i = n - 1
    while i > 0 {
        if b[i] == 46 {
            return str_from_u8(b, 0, i)
        }
        i -= 1
    }
    return base
}

/// Lexically normalizes POSIX path `p` (collapses `//`, strips `.`, resolves `..`).
pub fn path_normalize(p: str) -> str {
    let n = len(p)
    if n == 0 { return "." }
    mut b = u8_buf(n)
    u8_write_str(b, 0, p)
    mut is_abs = 0
    if b[0] == 47 { is_abs = 1 }
    mut seg_off = i64_buf(n + 1)
    mut seg_len = i64_buf(n + 1)
    mut seg_is_dd = u8_buf(n + 1)
    mut depth = 0
    mut i = 0
    while i < n {
        while i < n && b[i] == 47 { i += 1 }
        if i >= n { break }
        let start = i
        while i < n && b[i] != 47 { i += 1 }
        let sl = i - start
        if sl == 1 && b[start] == 46 {
            // skip "."
        } else if sl == 2 && b[start] == 46 && b[start + 1] == 46 {
            if depth > 0 && seg_is_dd[depth - 1] == 0 {
                depth -= 1
            } else if is_abs == 0 {
                seg_off[depth] = start
                seg_len[depth] = sl
                seg_is_dd[depth] = 1
                depth += 1
            }
        } else {
            seg_off[depth] = start
            seg_len[depth] = sl
            seg_is_dd[depth] = 0
            depth += 1
        }
    }
    if depth == 0 {
        if is_abs != 0 { return "/" }
        return "."
    }
    mut out = bytes_buf_with_cap(n + 2)
    if is_abs != 0 { bytes_buf_push_u8(out, 47) }
    mut k = 0
    while k < depth {
        if k > 0 { bytes_buf_push_u8(out, 47) }
        bytes_buf_push_bytes(out, b, seg_off[k], seg_len[k])
        k += 1
    }
    return bytes_buf_to_str(out)
}
