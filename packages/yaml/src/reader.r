// ---------------------------------------------------------------------------
// 2. Zero-Allocation On-Demand Pull Reader (YamlReader)
// ---------------------------------------------------------------------------

struct YamlReader {
    // pos[0]=cur, pos[1]=end, pos[2]=err,
    // pos[3]=last_str_off, pos[4]=last_str_len, pos[5]=last_str_in_scratch,
    // pos[6]=last_i64, pos[7]=val_ls (line start of active line)
    pos: i64_buf,
    tmp: i64_buf,
    fval: f64_buf,
    scratch: u8_buf,
    scratch_cap: int,
    max_depth: int
}

pub fn yr_new(scratch_cap: int, max_depth: int) -> YamlReader {
    return YamlReader {
        pos: i64_buf(8),
        tmp: i64_buf(8),
        fval: f64_buf(2),
        scratch: u8_buf(scratch_cap),
        scratch_cap: scratch_cap,
        max_depth: max_depth
    }
}

pub fn yr_reset(mut r: YamlReader, start: int, end: int) -> int {
    r.pos[0] = start
    r.pos[1] = end
    r.pos[2] = 0
    r.pos[3] = 0
    r.pos[4] = 0
    r.pos[5] = 0
    r.pos[6] = 0
    r.pos[7] = start
    return 0
}

pub fn yr_err(r: YamlReader) -> int { return r.pos[2] }
pub fn yr_pos(r: YamlReader) -> int { return r.pos[0] }
pub fn yr_last_str_off(r: YamlReader) -> int { return r.pos[3] }
pub fn yr_last_str_len(r: YamlReader) -> int { return r.pos[4] }
pub fn yr_last_str_in_scratch(r: YamlReader) -> int { return r.pos[5] }

pub fn yr_skip_doc_start(src: u8_buf, mut r: YamlReader) -> int {
    let end = r.pos[1]
    mut ls = r.pos[0]
    while ls < end {
        let lerr = yaml_next_content_line(src, ls, end, r.tmp)
        if lerr != 0 { r.pos[2] = lerr; return 0 }
        let mk = r.tmp[3]
        if mk == 1 || mk == 2 {
            ls = yaml_after_eol(src, r.tmp[1] + 3, end)
        } else if mk == 3 {
            r.pos[0] = end
            r.pos[7] = end
            return 0
        } else {
            r.pos[0] = r.tmp[0]
            r.pos[7] = r.tmp[0]
            return 1
        }
    }
    r.pos[0] = end
    return 0
}

// Reads next block mapping key at `base_indent`.
// Returns 1 on key found (last_str_* populated, r.pos[0] right after ':'),
//         0 on dedent / document end / EOF (cursor stays at next line start),
//        -1 on syntax or tab error.
pub fn yr_next_map_key(src: u8_buf, mut r: YamlReader, base_indent: int) -> int {
    let end = r.pos[1]
    let lerr = yaml_next_content_line(src, r.pos[0], end, r.tmp)
    if lerr != 0 { r.pos[2] = lerr; return -1 }
    let mk = r.tmp[3]
    let ind = r.tmp[2]
    let p = r.tmp[1]
    if mk != 0 || ind < base_indent {
        r.pos[0] = r.tmp[0]
        return 0
    }
    if ind > base_indent {
        r.pos[2] = 3
        r.pos[0] = p
        return -1
    }
    if yaml_is_seq_dash(src, p, end) != 0 {
        r.pos[2] = 9    // a sequence where a mapping was expected
        r.pos[0] = p
        return -1
    }
    let colon = yaml_find_line_colon(src, p, end)
    if colon < 0 {
        r.pos[2] = 2
        r.pos[0] = p
        return -1
    }
    let ck = src[p]
    if ck == 34 {
        let q = yaml_scan_dquote_fast(src, p + 1, colon)
        if q >= 0 {
            r.pos[3] = p + 1; r.pos[4] = q - (p + 1); r.pos[5] = 0
        } else {
            let err = yaml_unescape_dquote(src, p + 1, colon, r.scratch, 0, r.scratch_cap, r.tmp)
            if err != 0 { r.pos[2] = err; return -1 }
            r.pos[3] = 0; r.pos[4] = r.tmp[1]; r.pos[5] = 1
        }
    } else if ck == 39 {
        let err = yaml_parse_squote(src, p + 1, colon, r.scratch, 0, r.scratch_cap, r.tmp)
        if err != 0 { r.pos[2] = err; return -1 }
        r.pos[3] = r.tmp[1]; r.pos[4] = r.tmp[2]; r.pos[5] = r.tmp[3]
    } else {
        mut ke = colon
        while ke > p && (src[ke - 1] == 32 || src[ke - 1] == 9) { ke -= 1 }
        r.pos[3] = p
        r.pos[4] = ke - p
        r.pos[5] = 0
    }
    r.pos[7] = r.tmp[0]
    r.pos[0] = colon + 1
    return 1
}

pub fn yr_key_eq(src: u8_buf, r: YamlReader, key: str) -> int {
    if r.pos[5] != 0 { return u8_eq(r.scratch, r.pos[3], r.pos[4], key) }
    return u8_eq(src, r.pos[3], r.pos[4], key)
}

pub fn yr_next_seq_item(src: u8_buf, mut r: YamlReader, base_indent: int) -> int {
    let end = r.pos[1]
    let lerr = yaml_next_content_line(src, r.pos[0], end, r.tmp)
    if lerr != 0 { r.pos[2] = lerr; return -1 }
    let mk = r.tmp[3]
    let ind = r.tmp[2]
    let p = r.tmp[1]
    if mk != 0 || ind < base_indent {
        r.pos[0] = r.tmp[0]
        return 0
    }
    if ind > base_indent {
        r.pos[2] = 3
        return -1
    }
    if yaml_is_seq_dash(src, p, end) == 0 {
        r.pos[0] = r.tmp[0]
        return 0
    }
    r.pos[7] = r.tmp[0]
    r.pos[0] = p + 1
    return 1
}

// Start of the value on this line, past an anchor
fn yr_value_start(src: u8_buf, r: YamlReader) -> int {
    let end = r.pos[1]
    let p = yaml_skip_spaces(src, r.pos[0], end)
    if p < end && src[p] == 38 {
        return yaml_skip_spaces(src, yaml_scan_name_end(src, p + 1, end), end)
    }
    return p
}

// The reader keeps no anchors: an alias gets an error of its own
fn yr_wrong_value(src: u8_buf, mut r: YamlReader, p: int) -> int {
    r.pos[2] = if p < r.pos[1] && src[p] == 42 { yaml_err_alias() } else { yaml_err_type() }
    return 0
}

// Position after the bracket that closes the flow collection at `p0`, or -1
fn yr_flow_end(src: u8_buf, p0: int, end: int) -> int {
    mut fdepth = 1
    mut q = p0 + 1
    mut in_dq = 0
    mut in_sq = 0
    while q < end && fdepth > 0 {
        let c = src[q]
        if in_dq != 0 {
            if c == 92 { q += 2 }
            else { if c == 34 { in_dq = 0 }; q += 1 }
        } else if in_sq != 0 {
            if c == 39 {
                if q + 1 < end && src[q + 1] == 39 { q += 2 }
                else { in_sq = 0; q += 1 }
            } else { q += 1 }
        } else {
            if c == 34 { in_dq = 1 }
            else if c == 39 { in_sq = 1 }
            else if c == 123 || c == 91 { fdepth += 1 }
            else if c == 125 || c == 93 { fdepth -= 1 }
            else if c == 35 { q = yaml_find_eol(src, q, end) - 1 }
            q += 1
        }
    }
    if fdepth != 0 { return -1 }
    return q
}

pub fn yr_i64(src: u8_buf, mut r: YamlReader) -> int {
    let end = r.pos[1]
    let p = yr_value_start(src, r)
    let pe = yaml_scan_plain_end(src, p, end, 0, 0)
    let k = yaml_classify_plain(src, p, pe, r.tmp, r.fval)
    r.pos[0] = yaml_after_eol(src, pe, end)
    if k != 4 { return yr_wrong_value(src, r, p) }
    r.pos[6] = r.tmp[1]
    return r.tmp[1]
}

pub fn yr_f64(src: u8_buf, mut r: YamlReader) -> float {
    let end = r.pos[1]
    let p = yr_value_start(src, r)
    let pe = yaml_scan_plain_end(src, p, end, 0, 0)
    let k = yaml_classify_plain(src, p, pe, r.tmp, r.fval)
    r.pos[0] = yaml_after_eol(src, pe, end)
    if k != 4 && k != 5 { yr_wrong_value(src, r, p); return 0.0 }
    return r.fval[0]
}

pub fn yr_bool(src: u8_buf, mut r: YamlReader) -> int {
    let end = r.pos[1]
    let p = yr_value_start(src, r)
    let pe = yaml_scan_plain_end(src, p, end, 0, 0)
    let k = yaml_classify_plain(src, p, pe, r.tmp, r.fval)
    r.pos[0] = yaml_after_eol(src, pe, end)
    if k == 3 { return 1 }
    if k == 2 { return 0 }
    return yr_wrong_value(src, r, p)
}

pub fn yr_null(src: u8_buf, mut r: YamlReader) -> int {
    let end = r.pos[1]
    let p = yr_value_start(src, r)
    let pe = yaml_scan_plain_end(src, p, end, 0, 0)
    let k = yaml_classify_plain(src, p, pe, r.tmp, r.fval)
    r.pos[0] = yaml_after_eol(src, pe, end)
    if k == 1 { return 1 }
    return yr_wrong_value(src, r, p)
}

pub fn yr_str(src: u8_buf, mut r: YamlReader) -> int {
    let end = r.pos[1]
    let p = yr_value_start(src, r)
    if p < end && (src[p] == 124 || src[p] == 62) {
        let key_ind = yaml_skip_spaces(src, r.pos[7], end) - r.pos[7]
        let berr = yaml_parse_block_scalar(src, p, end, key_ind, r.scratch, 0, r.scratch_cap, r.tmp)
        if berr != 0 { r.pos[2] = berr; return 0 }
        r.pos[0] = r.tmp[0]
        r.pos[3] = 0
        r.pos[4] = r.tmp[1]
        r.pos[5] = 1
        return 1
    }
    if p < end && src[p] == 34 {
        let q = yaml_scan_dquote_fast(src, p + 1, end)
        if q >= 0 {
            let nx = yaml_skip_inline_comment(src, q + 1, end)
            if nx < 0 { r.pos[2] = 2; return 0 }
            r.pos[0] = nx
            r.pos[3] = p + 1; r.pos[4] = q - (p + 1); r.pos[5] = 0
            return 1
        }
        let err = yaml_unescape_dquote(src, p + 1, end, r.scratch, 0, r.scratch_cap, r.tmp)
        if err != 0 { r.pos[2] = err; return 0 }
        let nx = yaml_skip_inline_comment(src, r.tmp[0], end)
        if nx < 0 { r.pos[2] = 2; return 0 }
        r.pos[0] = nx
        r.pos[3] = 0; r.pos[4] = r.tmp[1]; r.pos[5] = 1
        return 1
    }
    if p < end && src[p] == 39 {
        let err = yaml_parse_squote(src, p + 1, end, r.scratch, 0, r.scratch_cap, r.tmp)
        if err != 0 { r.pos[2] = err; return 0 }
        let nx = yaml_skip_inline_comment(src, r.tmp[0], end)
        if nx < 0 { r.pos[2] = 2; return 0 }
        r.pos[0] = nx
        r.pos[3] = r.tmp[1]; r.pos[4] = r.tmp[2]; r.pos[5] = r.tmp[3]
        return 1
    }
    if p < end && src[p] == 42 { return yr_wrong_value(src, r, p) }
    let pe = yaml_scan_plain_end(src, p, end, 0, 0)
    r.pos[0] = yaml_after_eol(src, pe, end)
    r.pos[3] = p
    r.pos[4] = pe - p
    r.pos[5] = 0
    return 1
}

pub fn yr_str_eq(src: u8_buf, r: YamlReader, target: str) -> int {
    return yr_key_eq(src, r, target)
}

pub fn yr_str_copy(src: u8_buf, r: YamlReader, mut dst: u8_buf, dst_off: int) -> int {
    if r.pos[5] != 0 { return buf_copy(dst, dst_off, r.scratch, r.pos[3], r.pos[4]) }
    return buf_copy(dst, dst_off, src, r.pos[3], r.pos[4])
}

// Skips any YAML value (inline scalar, flow {...}/[...], block scalar, or nested block subtree).
pub fn yr_skip_value(src: u8_buf, mut r: YamlReader, parent_indent: int) -> int {
    let end = r.pos[1]
    mut p = yaml_skip_spaces(src, r.pos[0], end)
    if p < end && src[p] == 38 {
        let ae = yaml_scan_name_end(src, p + 1, end)
        p = yaml_skip_spaces(src, ae, end)
    }
    if p < end && yaml_is_eol_byte(src[p]) == 0 && (src[p] != 35 || p == r.pos[0]) {
        let ch = src[p]
        if ch == 124 || ch == 62 {
            let berr = yaml_parse_block_scalar(src, p, end, parent_indent, r.scratch, 0, r.scratch_cap, r.tmp)
            if berr != 0 { r.pos[2] = berr; return 0 }
            r.pos[0] = r.tmp[0]
            return 1
        }
        if ch == 123 || ch == 91 {
            let q = yr_flow_end(src, p, end)
            if q < 0 { r.pos[2] = 1; return 0 }
            r.pos[0] = yaml_after_eol(src, q, end)
            return 1
        }
        if ch == 34 {
            let q = yaml_scan_dquote_fast(src, p + 1, end)
            if q >= 0 {
                r.pos[0] = yaml_after_eol(src, q + 1, end)
                return 1
            }
            let err = yaml_validate_dquote(src, p + 1, end, r.tmp)
            if err != 0 { r.pos[2] = err; return 0 }
            r.pos[0] = yaml_after_eol(src, r.tmp[0], end)
            return 1
        }
        if ch == 39 {
            let err = yaml_validate_squote(src, p + 1, end, r.tmp)
            if err != 0 { r.pos[2] = err; return 0 }
            r.pos[0] = yaml_after_eol(src, r.tmp[0], end)
            return 1
        }
        r.pos[0] = yaml_after_eol(src, p, end)
        return 1
    }

    // Nested block lines indented > parent_indent (or same-indent '-' seq)
    mut ls = yaml_after_eol(src, p, end)
    while ls < end {
        let lerr = yaml_next_content_line(src, ls, end, r.tmp)
        if lerr != 0 { r.pos[2] = lerr; return 0 }
        let mk = r.tmp[3]
        let nind = r.tmp[2]
        let np = r.tmp[1]
        if mk != 0 || nind < parent_indent {
            r.pos[0] = r.tmp[0]
            return 1
        }
        if nind == parent_indent && yaml_is_seq_dash(src, np, end) == 0 {
            r.pos[0] = r.tmp[0]
            return 1
        }
        ls = yaml_after_eol(src, np, end)
    }
    r.pos[0] = end
    return 1
}

