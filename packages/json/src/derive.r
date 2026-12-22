// ---------------------------------------------------------------------------
// 5. Compile-Time Codegen (`derive_json!`) via Rush `comptime` Reflection
// ---------------------------------------------------------------------------

pub fn json_default_int() -> int { return 0 }
pub fn json_default_float() -> float { return 0.0 }
pub fn json_default_f64() -> float { return 0.0 }
pub fn json_default_bool() -> bool { return false }
pub fn json_default_str() -> str { return "" }
pub fn json_default_i64_buf() -> i64_buf { return i64_buf(0) }
pub fn json_default_f64_buf() -> f64_buf { return f64_buf(0) }

pub fn json_write_field_int(mut w: JsonWriter, v: int) -> int { return jw_i64(w, v) }
pub fn json_write_field_float(mut w: JsonWriter, v: float) -> int { return jw_f64(w, v) }
pub fn json_write_field_f64(mut w: JsonWriter, v: float) -> int { return jw_f64(w, v) }

pub fn json_write_field_bool(mut w: JsonWriter, v: bool) -> int {
    if v { return jw_bool(w, 1) }
    return jw_bool(w, 0)
}

pub fn json_write_field_str(mut w: JsonWriter, v: str) -> int { return jw_str(w, v) }

pub fn json_write_field_i64_buf(mut w: JsonWriter, v: i64_buf) -> int {
    let n = len(v)
    let err = jw_begin_arr(w)
    if err != 0 { return err }
    mut i = 0
    while i < n {
        let e = jw_i64(w, v[i])
        if e != 0 { return e }
        i += 1
    }
    return jw_end_arr(w)
}

pub fn json_write_field_f64_buf(mut w: JsonWriter, v: f64_buf) -> int {
    let n = len(v)
    let err = jw_begin_arr(w)
    if err != 0 { return err }
    mut i = 0
    while i < n {
        let e = jw_f64(w, v[i])
        if e != 0 { return e }
        i += 1
    }
    return jw_end_arr(w)
}

pub fn json_read_field_int(src: u8_buf, mut r: JsonReader) -> int {
    return jr_i64(src, r)
}

pub fn json_read_field_float(src: u8_buf, mut r: JsonReader) -> float {
    return jr_f64(src, r)
}

pub fn json_read_field_f64(src: u8_buf, mut r: JsonReader) -> float {
    return jr_f64(src, r)
}

pub fn json_read_field_bool(src: u8_buf, mut r: JsonReader) -> bool {
    if jr_bool(src, r) != 0 { return true }
    return false
}

pub fn json_read_field_str(src: u8_buf, mut r: JsonReader) -> str {
    if jr_str(src, r) == 0 { return "" }
    if r.pos[5] != 0 { return str_from_u8(r.scratch, r.pos[3], r.pos[4]) }
    return str_from_u8(src, r.pos[3], r.pos[4])
}

pub fn json_read_field_i64_buf(src: u8_buf, mut r: JsonReader) -> i64_buf {
    if jr_begin_arr(src, r) == 0 { return i64_buf(0) }
    mut est = jr_next_elem(src, r, 1)
    if est <= 0 { return i64_buf(0) }
    mut cap = 32
    mut tmp = i64_buf(cap)
    mut count = 0
    while est > 0 {
        let val = jr_i64(src, r)
        if jr_err(r) != 0 { return i64_buf(0) }
        if count >= cap {
            let new_cap = cap * 2
            mut grown = i64_buf(new_cap)
            buf_copy(grown, 0, tmp, 0, count)
            tmp = grown
            cap = new_cap
        }
        tmp[count] = val
        count += 1
        est = jr_next_elem(src, r, 0)
    }
    if count == cap { return tmp }
    mut exact = i64_buf(count)
    buf_copy(exact, 0, tmp, 0, count)
    return exact
}

pub fn json_read_field_f64_buf(src: u8_buf, mut r: JsonReader) -> f64_buf {
    if jr_begin_arr(src, r) == 0 { return f64_buf(0) }
    mut est = jr_next_elem(src, r, 1)
    if est <= 0 { return f64_buf(0) }
    mut cap = 32
    mut tmp = f64_buf(cap)
    mut count = 0
    while est > 0 {
        let val = jr_f64(src, r)
        if jr_err(r) != 0 { return f64_buf(0) }
        if count >= cap {
            let new_cap = cap * 2
            mut grown = f64_buf(new_cap)
            buf_copy(grown, 0, tmp, 0, count)
            tmp = grown
            cap = new_cap
        }
        tmp[count] = val
        count += 1
        est = jr_next_elem(src, r, 0)
    }
    if count == cap { return tmp }
    mut exact = f64_buf(count)
    buf_copy(exact, 0, tmp, 0, count)
    return exact
}

pub fn json_tape_field_int(src: u8_buf, t: JsonTape, idx: int) -> int {
    if idx < 0 { return 0 }
    return json_tape_i64(t, idx)
}

pub fn json_tape_field_float(src: u8_buf, t: JsonTape, idx: int) -> float {
    if idx < 0 { return 0.0 }
    return json_tape_f64(t, idx)
}

pub fn json_tape_field_f64(src: u8_buf, t: JsonTape, idx: int) -> float {
    if idx < 0 { return 0.0 }
    return json_tape_f64(t, idx)
}

pub fn json_tape_field_bool(src: u8_buf, t: JsonTape, idx: int) -> bool {
    if idx >= 0 && json_tape_bool(t, idx) != 0 { return true }
    return false
}

pub fn json_tape_field_str(src: u8_buf, t: JsonTape, idx: int) -> str {
    if idx < 0 { return "" }
    let k = t.kinds[idx]
    if k == 6 { return str_from_u8(src, t.a[idx], t.b[idx]) }
    if k == 7 { return str_from_u8(t.scratch, t.a[idx], t.b[idx]) }
    return ""
}

pub fn json_tape_field_i64_buf(src: u8_buf, t: JsonTape, arr_idx: int) -> i64_buf {
    if arr_idx < 0 || t.kinds[arr_idx] != 10 { return i64_buf(0) }
    let cnt = t.b[arr_idx]
    mut out = i64_buf(cnt)
    let end_idx = t.a[arr_idx]
    mut cur = arr_idx + 1
    mut n = 0
    while cur < end_idx && n < cnt {
        out[n] = json_tape_i64(t, cur)
        cur = json_tape_next(t, cur)
        n += 1
    }
    return out
}

pub fn json_tape_field_f64_buf(src: u8_buf, t: JsonTape, arr_idx: int) -> f64_buf {
    if arr_idx < 0 || t.kinds[arr_idx] != 10 { return f64_buf(0) }
    let cnt = t.b[arr_idx]
    mut out = f64_buf(cnt)
    let end_idx = t.a[arr_idx]
    mut cur = arr_idx + 1
    mut n = 0
    while cur < end_idx && n < cnt {
        out[n] = json_tape_f64(t, cur)
        cur = json_tape_next(t, cur)
        n += 1
    }
    return out
}

// 0 when the node at `idx0` can fill a field of the type, else 9 (type error).
// A missing node or null leaves the default. Without these a number too large
// for an integer, or a string, would be read as its position in the tape.
pub fn json_tape_check_int(src: u8_buf, t: JsonTape, idx0: int) -> int {
    let idx = idx0
    if idx < 0 { return 0 }
    let k = t.kinds[idx]
    if k == 1 || k == 4 { return 0 }
    return 9
}

pub fn json_tape_check_float(src: u8_buf, t: JsonTape, idx0: int) -> int {
    let idx = idx0
    if idx < 0 { return 0 }
    let k = t.kinds[idx]
    if k == 1 || k == 4 || k == 5 { return 0 }
    return 9
}

pub fn json_tape_check_f64(src: u8_buf, t: JsonTape, idx0: int) -> int {
    let idx = idx0
    if idx < 0 { return 0 }
    let k = t.kinds[idx]
    if k == 1 || k == 4 || k == 5 { return 0 }
    return 9
}

pub fn json_tape_check_bool(src: u8_buf, t: JsonTape, idx0: int) -> int {
    let idx = idx0
    if idx < 0 { return 0 }
    let k = t.kinds[idx]
    if k == 1 || k == 2 || k == 3 { return 0 }
    return 9
}

pub fn json_tape_check_str(src: u8_buf, t: JsonTape, idx0: int) -> int {
    let idx = idx0
    if idx < 0 { return 0 }
    let k = t.kinds[idx]
    if k == 1 || k == 6 || k == 7 { return 0 }
    return 9
}

pub fn json_tape_check_i64_buf(src: u8_buf, t: JsonTape, idx0: int) -> int {
    let idx = idx0
    if idx < 0 || t.kinds[idx] == 1 { return 0 }
    if t.kinds[idx] != 10 { return 9 }
    let end_idx = t.a[idx]
    mut cur = idx + 1
    while cur < end_idx {
        let k = t.kinds[cur]
        if k != 4 { return 9 }
        cur = json_tape_next(t, cur)
    }
    return 0
}

pub fn json_tape_check_f64_buf(src: u8_buf, t: JsonTape, idx0: int) -> int {
    let idx = idx0
    if idx < 0 || t.kinds[idx] == 1 { return 0 }
    if t.kinds[idx] != 10 { return 9 }
    let end_idx = t.a[idx]
    mut cur = idx + 1
    while cur < end_idx {
        let k = t.kinds[cur]
        if k != 4 && k != 5 { return 9 }
        cur = json_tape_next(t, cur)
    }
    return 0
}

comptime fn derive_json(T) {
    pub fn json_default_${T}() -> $T {
        return $T {
            comptime for f in @fields(T) {
                ${f.name}: json_default_${f.type}(),
            }
        }
    }

    pub fn ${T}_to_json(mut w: JsonWriter, v: $T) -> int {
        let e0 = jw_begin_obj(w)
        if e0 != 0 { return e0 }
        comptime for f in @fields(T) {
            jw_key_raw(w, "${f.name}")
            json_write_field_${f.type}(w, v.${f.name})
        }
        return jw_end_obj(w)
    }

    pub fn ${T}_to_ndjson(mut w: JsonWriter, v: $T) -> int {
        let e = ${T}_to_json(w, v)
        if e != 0 { return e }
        return jw_newline(w)
    }

    pub fn ${T}_from_json_into(src: u8_buf, mut r: JsonReader, mut out: $T) -> int {
        if jr_begin_obj(src, r) == 0 { return jr_err(r) }
        mut first = 1
        while 1 {
            let kst = jr_next_key(src, r, first)
            if kst < 0 { return jr_err(r) }
            if kst == 0 { break }
            first = 0
            let klen = jr_last_str_len(r)
            mut matched = 0
            comptime for f in @fields(T) {
                if matched == 0 && klen == len("${f.name}") && jr_key_eq(src, r, "${f.name}") != 0 {
                    out.${f.name} = json_read_field_${f.type}(src, r)
                    matched = 1
                }
            }
            if matched == 0 {
                if jr_skip_value(src, r) == 0 { return jr_err(r) }
            }
            if jr_err(r) != 0 { return jr_err(r) }
        }
        return 0
    }

    pub fn json_tape_check_${T}(src: u8_buf, t: JsonTape, obj_idx: int) -> int {
        if obj_idx < 0 || t.kinds[obj_idx] == 1 { return 0 }
        if json_tape_kind(t, obj_idx) != 8 { return 9 }
        let end_idx = t.a[obj_idx]
        mut cur = obj_idx + 1
        while cur < end_idx {
            let vi = cur + 1
            let klen = t.b[cur]
            mut matched = 0
            comptime for f in @fields(T) {
                if matched == 0 && klen == len("${f.name}") && json_tape_str_eq(src, t, cur, "${f.name}") != 0 {
                    let bad = json_tape_check_${f.type}(src, t, vi)
                    if bad != 0 { return bad }
                    matched = 1
                }
            }
            cur = json_tape_next(t, vi)
        }
        return 0
    }

    fn ${T}_fill_json_tape(src: u8_buf, t: JsonTape, obj_idx: int, mut out: $T) -> int {
        if obj_idx < 0 || json_tape_kind(t, obj_idx) != 8 { return 9 }
        let end_idx = t.a[obj_idx]
        mut cur = obj_idx + 1
        while cur < end_idx {
            let vi = cur + 1
            let klen = t.b[cur]
            mut matched = 0
            comptime for f in @fields(T) {
                if matched == 0 && klen == len("${f.name}") && json_tape_str_eq(src, t, cur, "${f.name}") != 0 {
                    out.${f.name} = json_tape_field_${f.type}(src, t, vi)
                    matched = 1
                }
            }
            cur = json_tape_next(t, vi)
        }
        return 0
    }

    // The whole tree is checked before anything is written to `out`
    pub fn ${T}_from_json_tape(src: u8_buf, t: JsonTape, obj_idx: int, mut out: $T) -> int {
        if obj_idx < 0 || json_tape_kind(t, obj_idx) != 8 { return 9 }
        let bad = json_tape_check_${T}(src, t, obj_idx)
        if bad != 0 { return bad }
        return ${T}_fill_json_tape(src, t, obj_idx, out)
    }

    pub fn json_write_field_${T}(mut w: JsonWriter, v: $T) -> int {
        return ${T}_to_json(w, v)
    }

    pub fn json_read_field_${T}(src: u8_buf, mut r: JsonReader) -> $T {
        mut res = json_default_${T}()
        ${T}_from_json_into(src, r, res)
        return res
    }

    pub fn json_tape_field_${T}(src: u8_buf, t: JsonTape, idx: int) -> $T {
        mut res = json_default_${T}()
        ${T}_fill_json_tape(src, t, idx, res)
        return res
    }
}
