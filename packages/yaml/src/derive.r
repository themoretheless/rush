// ---------------------------------------------------------------------------
// 5. Compile-Time Codegen (`derive_yaml!`) via Rush `comptime` Reflection
// ---------------------------------------------------------------------------

// Whether the value is a flow mapping with something in it
pub fn yr_at_flow_map(src: u8_buf, r: YamlReader) -> int {
    let p = yr_value_start(src, r)
    if p + 1 < r.pos[1] && src[p] == 123 && src[p + 1] != 125 { return 1 }
    return 0
}

// Reads that mapping into a tape of its own and leaves the cursor after it.
// Errors are reported through the reader.
pub fn yr_flow_tape(src: u8_buf, mut r: YamlReader) -> YamlTape {
    let end = r.pos[1]
    let p = yr_value_start(src, r)
    let q = yr_flow_end(src, p, end)
    let size = if q < 0 { 0 } else { q - p }
    mut t = yaml_tape_new(size * 2 + 8, size + 4, size + 8, r.max_depth)
    if q < 0 { r.pos[2] = yaml_err_eof(); return t }
    let nx = yaml_skip_inline_comment(src, q, end)
    if nx < 0 { r.pos[2] = yaml_err_syntax(); return t }
    r.pos[2] = yaml_parse_tape(src, p, q, t)
    r.pos[0] = nx
    return t
}

pub fn yr_enter_block_child(src: u8_buf, mut r: YamlReader, parent_indent: int) -> int {
    let end = r.pos[1]
    let p = yaml_skip_spaces(src, r.pos[0], end)
    // Inline empty flow map `{}` or seq `[]`
    if p + 1 < end && ((src[p] == 123 && src[p + 1] == 125) || (src[p] == 91 && src[p + 1] == 93)) {
        r.pos[0] = yaml_after_eol(src, p + 2, end)
        return -1
    }
    // A value on the same line is no block. Anchors, tags, null and comments
    // may precede one. The reader does not know what an alias stands for.
    if p < end && src[p] == 42 { yr_wrong_value(src, r, p); return -1 }
    if p < end && src[p] != 10 && src[p] != 13 && src[p] != 35 && src[p] != 38 && src[p] != 33 {
        let pe = yaml_scan_plain_end(src, p, end, 0, 0)
        if src[p] == 123 || src[p] == 91 || src[p] == 34 || src[p] == 39 || yaml_classify_plain(src, p, pe, r.tmp, r.fval) != 1 {
            r.pos[2] = 9
            return -1
        }
    }
    let ls = yaml_after_eol(src, p, end)
    let lerr = yaml_next_content_line(src, ls, end, r.tmp)
    if lerr != 0 { r.pos[2] = lerr; return -1 }
    r.pos[0] = r.tmp[0]
    let mk = r.tmp[3]
    let ind = r.tmp[2]
    let np = r.tmp[1]
    if mk == 0 && (ind > parent_indent || (ind == parent_indent && yaml_is_seq_dash(src, np, end) != 0)) {
        return ind
    }
    return -1
}

pub fn yaml_default_int() -> int { return 0 }
pub fn yaml_default_float() -> float { return 0.0 }
pub fn yaml_default_f64() -> float { return 0.0 }
pub fn yaml_default_bool() -> bool { return false }
pub fn yaml_default_str() -> str { return "" }
pub fn yaml_default_i64_buf() -> i64_buf { return i64_buf(0) }
pub fn yaml_default_f64_buf() -> f64_buf { return f64_buf(0) }

pub fn yaml_write_field_int(mut w: YamlWriter, v: int) -> int { return yw_i64(w, v) }
pub fn yaml_write_field_float(mut w: YamlWriter, v: float) -> int { return yw_f64(w, v) }
pub fn yaml_write_field_f64(mut w: YamlWriter, v: float) -> int { return yw_f64(w, v) }

pub fn yaml_write_field_bool(mut w: YamlWriter, v: bool) -> int {
    if v { return yw_bool(w, 1) }
    return yw_bool(w, 0)
}

pub fn yaml_write_field_str(mut w: YamlWriter, v: str) -> int { return yw_str(w, v) }

pub fn yaml_write_field_i64_buf(mut w: YamlWriter, v: i64_buf) -> int {
    let n = len(v)
    let err = yw_begin_seq(w)
    if err != 0 { return err }
    mut i = 0
    while i < n {
        let e = yw_i64(w, v[i])
        if e != 0 { return e }
        i += 1
    }
    return yw_end_seq(w)
}

pub fn yaml_write_field_f64_buf(mut w: YamlWriter, v: f64_buf) -> int {
    let n = len(v)
    let err = yw_begin_seq(w)
    if err != 0 { return err }
    mut i = 0
    while i < n {
        let e = yw_f64(w, v[i])
        if e != 0 { return e }
        i += 1
    }
    return yw_end_seq(w)
}

pub fn yaml_read_field_int(src: u8_buf, mut r: YamlReader, _base_ind: int) -> int {
    return yr_i64(src, r)
}

pub fn yaml_read_field_float(src: u8_buf, mut r: YamlReader, _base_ind: int) -> float {
    return yr_f64(src, r)
}

pub fn yaml_read_field_f64(src: u8_buf, mut r: YamlReader, _base_ind: int) -> float {
    return yr_f64(src, r)
}

pub fn yaml_read_field_bool(src: u8_buf, mut r: YamlReader, _base_ind: int) -> bool {
    if yr_bool(src, r) != 0 { return true }
    return false
}

pub fn yaml_read_field_str(src: u8_buf, mut r: YamlReader, _base_ind: int) -> str {
    if yr_str(src, r) == 0 { return "" }
    if r.pos[5] != 0 { return str_from_u8(r.scratch, r.pos[3], r.pos[4]) }
    return str_from_u8(src, r.pos[3], r.pos[4])
}

pub fn yaml_read_field_i64_buf(src: u8_buf, mut r: YamlReader, base_ind: int) -> i64_buf {
    let end = r.pos[1]
    let p0 = yaml_skip_spaces(src, r.pos[0], end)
    mut cap = 0
    mut tmp = i64_buf(0)
    mut count = 0

    if p0 < end && src[p0] == 91 {
        // Inline flow sequence `[1, 2, 3]`
        mut p = yaml_flow_skip_ws(src, p0 + 1, end)
        while p < end && src[p] != 93 {
            let pe = yaml_scan_plain_end(src, p, end, 0, 1)
            let k = yaml_classify_plain(src, p, pe, r.tmp, r.fval)
            if k != 4 { r.pos[2] = 9; return i64_buf(0) }
            if count >= cap {
                let nc = if cap == 0 { 32 } else { cap * 2 }
                mut grown = i64_buf(nc)
                if count > 0 { buf_copy(grown, 0, tmp, 0, count) }
                tmp = grown; cap = nc
            }
            tmp[count] = r.tmp[1]
            count += 1
            p = yaml_flow_skip_ws(src, pe, end)
            if p < end && src[p] == 44 { p = yaml_flow_skip_ws(src, p + 1, end) }
            else { break }
        }
        if p >= end || src[p] != 93 { r.pos[2] = 2; return i64_buf(0) }
        r.pos[0] = yaml_after_eol(src, p + 1, end)
    } else {
        let seq_ind = yr_enter_block_child(src, r, base_ind)
        if seq_ind >= 0 {
            while 1 {
                let st = yr_next_seq_item(src, r, seq_ind)
                if st <= 0 { break }
                let val = yr_i64(src, r)
                if yr_err(r) != 0 { return i64_buf(0) }
                if count >= cap {
                    let nc = if cap == 0 { 32 } else { cap * 2 }
                    mut grown = i64_buf(nc)
                    if count > 0 { buf_copy(grown, 0, tmp, 0, count) }
                    tmp = grown; cap = nc
                }
                tmp[count] = val
                count += 1
            }
        }
    }
    if count == 0 { return i64_buf(0) }
    if count == cap { return tmp }
    mut exact = i64_buf(count)
    buf_copy(exact, 0, tmp, 0, count)
    return exact
}

pub fn yaml_read_field_f64_buf(src: u8_buf, mut r: YamlReader, base_ind: int) -> f64_buf {
    let end = r.pos[1]
    let p0 = yaml_skip_spaces(src, r.pos[0], end)
    mut cap = 0
    mut tmp = f64_buf(0)
    mut count = 0

    if p0 < end && src[p0] == 91 {
        mut p = yaml_flow_skip_ws(src, p0 + 1, end)
        while p < end && src[p] != 93 {
            let pe = yaml_scan_plain_end(src, p, end, 0, 1)
            let k = yaml_classify_plain(src, p, pe, r.tmp, r.fval)
            if k != 4 && k != 5 { r.pos[2] = 9; return f64_buf(0) }
            if count >= cap {
                let nc = if cap == 0 { 32 } else { cap * 2 }
                mut grown = f64_buf(nc)
                if count > 0 { buf_copy(grown, 0, tmp, 0, count) }
                tmp = grown; cap = nc
            }
            tmp[count] = r.fval[0]
            count += 1
            p = yaml_flow_skip_ws(src, pe, end)
            if p < end && src[p] == 44 { p = yaml_flow_skip_ws(src, p + 1, end) }
            else { break }
        }
        if p >= end || src[p] != 93 { r.pos[2] = 2; return f64_buf(0) }
        r.pos[0] = yaml_after_eol(src, p + 1, end)
    } else {
        let seq_ind = yr_enter_block_child(src, r, base_ind)
        if seq_ind >= 0 {
            while 1 {
                let st = yr_next_seq_item(src, r, seq_ind)
                if st <= 0 { break }
                let val = yr_f64(src, r)
                if yr_err(r) != 0 { return f64_buf(0) }
                if count >= cap {
                    let nc = if cap == 0 { 32 } else { cap * 2 }
                    mut grown = f64_buf(nc)
                    if count > 0 { buf_copy(grown, 0, tmp, 0, count) }
                    tmp = grown; cap = nc
                }
                tmp[count] = val
                count += 1
            }
        }
    }
    if count == 0 { return f64_buf(0) }
    if count == cap { return tmp }
    mut exact = f64_buf(count)
    buf_copy(exact, 0, tmp, 0, count)
    return exact
}

pub fn yaml_tape_field_int(src: u8_buf, t: YamlTape, idx0: int) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    if idx < 0 { return 0 }
    return yaml_tape_i64(t, idx)
}

pub fn yaml_tape_field_float(src: u8_buf, t: YamlTape, idx0: int) -> float {
    if idx0 < 0 { return 0.0 }
    return yaml_tape_f64(t, idx0)
}

pub fn yaml_tape_field_f64(src: u8_buf, t: YamlTape, idx0: int) -> float {
    if idx0 < 0 { return 0.0 }
    return yaml_tape_f64(t, idx0)
}

pub fn yaml_tape_field_bool(src: u8_buf, t: YamlTape, idx0: int) -> bool {
    if idx0 >= 0 && yaml_tape_bool(t, idx0) != 0 { return true }
    return false
}

pub fn yaml_tape_field_str(src: u8_buf, t: YamlTape, idx0: int) -> str {
    let idx = yaml_tape_resolve(t, idx0)
    if idx < 0 { return "" }
    let k = t.kinds[idx]
    if k == 6 { return str_from_u8(src, t.a[idx], t.b[idx]) }
    if k == 7 { return str_from_u8(t.scratch, t.a[idx], t.b[idx]) }
    return ""
}

pub fn yaml_tape_field_i64_buf(src: u8_buf, t: YamlTape, seq_idx0: int) -> i64_buf {
    let seq_idx = yaml_tape_resolve(t, seq_idx0)
    if seq_idx < 0 || t.kinds[seq_idx] != 10 { return i64_buf(0) }
    let cnt = t.b[seq_idx]
    mut out = i64_buf(cnt)
    let end_idx = t.a[seq_idx]
    mut cur = seq_idx + 1
    mut n = 0
    while cur < end_idx && n < cnt {
        out[n] = yaml_tape_i64(t, yaml_tape_resolve(t, cur))
        cur = yaml_tape_next(t, cur)
        n += 1
    }
    return out
}

pub fn yaml_tape_field_f64_buf(src: u8_buf, t: YamlTape, seq_idx0: int) -> f64_buf {
    let seq_idx = yaml_tape_resolve(t, seq_idx0)
    if seq_idx < 0 || t.kinds[seq_idx] != 10 { return f64_buf(0) }
    let cnt = t.b[seq_idx]
    mut out = f64_buf(cnt)
    let end_idx = t.a[seq_idx]
    mut cur = seq_idx + 1
    mut n = 0
    while cur < end_idx && n < cnt {
        out[n] = yaml_tape_f64(t, cur)
        cur = yaml_tape_next(t, cur)
        n += 1
    }
    return out
}

// 0 when the node at `idx0` can fill a field of the type, else 9 (type error).
// A missing node or null leaves the default. Without these a number too large
// for an integer, or a string, would be read as its position in the tape.
pub fn yaml_tape_check_int(src: u8_buf, t: YamlTape, idx0: int) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    if idx < 0 { return 0 }
    let k = t.kinds[idx]
    if k == 1 || k == 4 { return 0 }
    return 9
}

pub fn yaml_tape_check_float(src: u8_buf, t: YamlTape, idx0: int) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    if idx < 0 { return 0 }
    let k = t.kinds[idx]
    if k == 1 || k == 4 || k == 5 { return 0 }
    return 9
}

pub fn yaml_tape_check_f64(src: u8_buf, t: YamlTape, idx0: int) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    if idx < 0 { return 0 }
    let k = t.kinds[idx]
    if k == 1 || k == 4 || k == 5 { return 0 }
    return 9
}

pub fn yaml_tape_check_bool(src: u8_buf, t: YamlTape, idx0: int) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    if idx < 0 { return 0 }
    let k = t.kinds[idx]
    if k == 1 || k == 2 || k == 3 { return 0 }
    return 9
}

pub fn yaml_tape_check_str(src: u8_buf, t: YamlTape, idx0: int) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    if idx < 0 { return 0 }
    let k = t.kinds[idx]
    if k == 1 || k == 6 || k == 7 { return 0 }
    return 9
}

pub fn yaml_tape_check_i64_buf(src: u8_buf, t: YamlTape, idx0: int) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    if idx < 0 || t.kinds[idx] == 1 { return 0 }
    if t.kinds[idx] != 10 { return 9 }
    let end_idx = t.a[idx]
    mut cur = idx + 1
    while cur < end_idx {
        let k = t.kinds[yaml_tape_resolve(t, cur)]
        if k != 4 { return 9 }
        cur = yaml_tape_next(t, cur)
    }
    return 0
}

pub fn yaml_tape_check_f64_buf(src: u8_buf, t: YamlTape, idx0: int) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    if idx < 0 || t.kinds[idx] == 1 { return 0 }
    if t.kinds[idx] != 10 { return 9 }
    let end_idx = t.a[idx]
    mut cur = idx + 1
    while cur < end_idx {
        let k = t.kinds[yaml_tape_resolve(t, cur)]
        if k != 4 && k != 5 { return 9 }
        cur = yaml_tape_next(t, cur)
    }
    return 0
}

comptime fn derive_yaml(T) {
    pub fn yaml_default_${T}() -> $T {
        return $T {
            comptime for f in @fields(T) {
                ${f.name}: yaml_default_${f.type}(),
            }
        }
    }

    pub fn ${T}_to_yaml(mut w: YamlWriter, v: $T) -> int {
        let e0 = yw_begin_map(w)
        if e0 != 0 { return e0 }
        comptime for f in @fields(T) {
            yw_key_raw(w, "${f.name}")
            yaml_write_field_${f.type}(w, v.${f.name})
        }
        return yw_end_map(w)
    }

    pub fn ${T}_to_yaml_doc(mut w: YamlWriter, v: $T) -> int {
        let ed = yw_doc_start(w)
        if ed != 0 { return ed }
        return ${T}_to_yaml(w, v)
    }

    pub fn ${T}_from_yaml_into(src: u8_buf, mut r: YamlReader, base_indent: int, mut out: $T) -> int {
        while 1 {
            let kst = yr_next_map_key(src, r, base_indent)
            if kst < 0 { return yr_err(r) }
            if kst == 0 { break }
            let klen = yr_last_str_len(r)
            mut matched = 0
            comptime for f in @fields(T) {
                if matched == 0 && klen == len("${f.name}") && yr_key_eq(src, r, "${f.name}") != 0 {
                    out.${f.name} = yaml_read_field_${f.type}(src, r, base_indent)
                    matched = 1
                }
            }
            if matched == 0 {
                if yr_skip_value(src, r, base_indent) == 0 { return yr_err(r) }
            }
            if yr_err(r) != 0 { return yr_err(r) }
        }
        return 0
    }

    pub fn yaml_tape_check_${T}(src: u8_buf, t: YamlTape, map_idx0: int) -> int {
        let map_idx = yaml_tape_resolve(t, map_idx0)
        if map_idx < 0 || t.kinds[map_idx] == 1 { return 0 }
        if yaml_tape_kind(t, map_idx) != 8 { return 9 }
        let end_idx = t.a[map_idx]
        mut cur = map_idx + 1
        while cur < end_idx {
            let ykr = yaml_tape_resolve(t, cur)
            let yvi = yaml_tape_resolve(t, cur + 1)
            let klen = t.b[ykr]
            mut matched = 0
            comptime for f in @fields(T) {
                if matched == 0 && klen == len("${f.name}") && yaml_tape_str_eq(src, t, ykr, "${f.name}") != 0 {
                    let bad = yaml_tape_check_${f.type}(src, t, yvi)
                    if bad != 0 { return bad }
                    matched = 1
                }
            }
            cur = yaml_tape_next(t, cur + 1)
        }
        return 0
    }

    fn ${T}_fill_yaml_tape(src: u8_buf, t: YamlTape, map_idx0: int, mut out: $T) -> int {
        let map_idx = yaml_tape_resolve(t, map_idx0)
        if map_idx < 0 || yaml_tape_kind(t, map_idx) != 8 { return 9 }
        let end_idx = t.a[map_idx]
        mut cur = map_idx + 1
        while cur < end_idx {
            let ykr = yaml_tape_resolve(t, cur)
            let yvi = yaml_tape_resolve(t, cur + 1)
            let klen = t.b[ykr]
            mut matched = 0
            comptime for f in @fields(T) {
                if matched == 0 && klen == len("${f.name}") && yaml_tape_str_eq(src, t, ykr, "${f.name}") != 0 {
                    out.${f.name} = yaml_tape_field_${f.type}(src, t, yvi)
                    matched = 1
                }
            }
            cur = yaml_tape_next(t, cur + 1)
        }
        return 0
    }

    // The whole tree is checked before anything is written to `out`
    pub fn ${T}_from_yaml_tape(src: u8_buf, t: YamlTape, map_idx0: int, mut out: $T) -> int {
        if map_idx0 < 0 || yaml_tape_kind(t, yaml_tape_resolve(t, map_idx0)) != 8 { return 9 }
        let bad = yaml_tape_check_${T}(src, t, map_idx0)
        if bad != 0 { return bad }
        return ${T}_fill_yaml_tape(src, t, map_idx0, out)
    }

    pub fn yaml_write_field_${T}(mut w: YamlWriter, v: $T) -> int {
        return ${T}_to_yaml(w, v)
    }

    pub fn yaml_read_field_${T}(src: u8_buf, mut r: YamlReader, base_ind: int) -> $T {
        mut res = yaml_default_${T}()
        if yr_at_flow_map(src, r) != 0 {
            let t = yr_flow_tape(src, r)
            if yr_err(r) == 0 { r.pos[2] = ${T}_from_yaml_tape(src, t, 0, res) }
            return res
        }
        let child_ind = yr_enter_block_child(src, r, base_ind)
        if child_ind >= 0 {
            ${T}_from_yaml_into(src, r, child_ind, res)
        }
        return res
    }

    pub fn yaml_tape_field_${T}(src: u8_buf, t: YamlTape, idx0: int) -> $T {
        mut res = yaml_default_${T}()
        ${T}_fill_yaml_tape(src, t, idx0, res)
        return res
    }
}
