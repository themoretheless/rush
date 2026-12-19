// codegen — Format-Agnostic Pure-Rush Schema Parser & Source Emitter
//
// Parses Rush `struct Name { field: Type, ... }` declarations (no 32-struct comptime limit)
// into an AST table (`CodegenSchema`) and provides a zero-allocation source writer (`CgOut`)
// plus default-constructor generation (`cg_emit_default_for`, `cg_emit_defaults`).

pub fn cg_ok() -> int { return 0 }
pub fn cg_err_syntax() -> int { return 2 }
pub fn cg_err_type() -> int { return 3 }
pub fn cg_err_cap() -> int { return 8 }

pub fn cg_ty_int() -> int { return 1 }
pub fn cg_ty_float() -> int { return 2 }
pub fn cg_ty_f64() -> int { return 3 }
pub fn cg_ty_bool() -> int { return 4 }
pub fn cg_ty_str() -> int { return 5 }
pub fn cg_ty_i64_buf() -> int { return 6 }
pub fn cg_ty_f64_buf() -> int { return 7 }
pub fn cg_ty_struct() -> int { return 8 }

struct CodegenSchema {
    s_name_off: i64_buf,
    s_name_len: i64_buf,
    s_fstart: i64_buf,
    s_fcount: i64_buf,
    f_name_off: i64_buf,
    f_name_len: i64_buf,
    f_type_off: i64_buf,
    f_type_len: i64_buf,
    f_kind: i64_buf,
    f_nested_s: i64_buf,
    // meta[0]=n_structs, meta[1]=n_fields, meta[2]=err, meta[3]=err_pos
    meta: i64_buf,
    max_structs: int,
    max_fields: int
}

pub fn cg_schema_new(max_structs: int, max_fields: int) -> CodegenSchema {
    return CodegenSchema {
        s_name_off: i64_buf(max_structs),
        s_name_len: i64_buf(max_structs),
        s_fstart: i64_buf(max_structs),
        s_fcount: i64_buf(max_structs),
        f_name_off: i64_buf(max_fields),
        f_name_len: i64_buf(max_fields),
        f_type_off: i64_buf(max_fields),
        f_type_len: i64_buf(max_fields),
        f_kind: i64_buf(max_fields),
        f_nested_s: i64_buf(max_fields),
        meta: i64_buf(8),
        max_structs: max_structs,
        max_fields: max_fields
    }
}

pub fn cg_schema_reset(mut sc: CodegenSchema) -> int {
    sc.meta[0] = 0
    sc.meta[1] = 0
    sc.meta[2] = 0
    sc.meta[3] = 0
    return 0
}

pub fn cg_schema_structs(sc: CodegenSchema) -> int { return sc.meta[0] }
pub fn cg_schema_fields(sc: CodegenSchema) -> int { return sc.meta[1] }
pub fn cg_schema_err(sc: CodegenSchema) -> int { return sc.meta[2] }
pub fn cg_schema_err_pos(sc: CodegenSchema) -> int { return sc.meta[3] }

pub fn cg_is_ident_ch(c: int) -> int {
    if c == 95 { return 1 }
    if c >= 48 && c <= 57 { return 1 }
    if c >= 65 && c <= 90 { return 1 }
    if c >= 97 && c <= 122 { return 1 }
    return 0
}

pub fn cg_skip_ws_and_comments(src: u8_buf, p0: int, end: int) -> int {
    mut p = p0
    while p < end {
        let c = src[p]
        if c == 32 || c == 9 || c == 10 || c == 13 {
            p += 1
        } else if c == 47 && p + 1 < end && src[p + 1] == 47 {
            let nl = u8_find_byte(src, p + 2, end, 10)
            if nl < 0 { return end }
            p = nl + 1
        } else {
            return p
        }
    }
    return p
}

pub fn cg_scan_ident(src: u8_buf, p0: int, end: int) -> int {
    mut p = p0
    while p < end && cg_is_ident_ch(src[p]) != 0 {
        p += 1
    }
    return p
}

pub fn cg_skip_str_lit(src: u8_buf, q0: int, end: int) -> int {
    mut p = q0 + 1
    while p < end {
        let c = src[p]
        if c == 92 && p + 1 < end { p += 2 }
        else if c == 34 { return p + 1 }
        else { p += 1 }
    }
    return end
}

pub fn cg_slice_eq(a: u8_buf, aoff: int, alen: int, b: u8_buf, boff: int, blen: int) -> int {
    if alen != blen { return 0 }
    mut i = 0
    while i + 8 <= alen {
        if u8_le(a, aoff + i, 8) != u8_le(b, boff + i, 8) { return 0 }
        i += 8
    }
    while i < alen {
        if a[aoff + i] != b[boff + i] { return 0 }
        i += 1
    }
    return 1
}

fn cg_lookup_struct(sc: CodegenSchema, src: u8_buf, off: int, slen: int) -> int {
    let n = sc.meta[0]
    mut i = 0
    while i < n {
        if cg_slice_eq(src, sc.s_name_off[i], sc.s_name_len[i], src, off, slen) != 0 {
            return i
        }
        i += 1
    }
    return -1
}

fn cg_classify_type(src: u8_buf, off: int, tlen: int, mut sc: CodegenSchema) -> int {
    sc.meta[4] = -1
    if tlen == 3 {
        if u8_eq(src, off, 3, "int") != 0 { return 1 }
        if u8_eq(src, off, 3, "f64") != 0 { return 3 }
        if u8_eq(src, off, 3, "str") != 0 { return 5 }
    } else if tlen == 4 {
        if u8_eq(src, off, 4, "bool") != 0 { return 4 }
    } else if tlen == 5 {
        if u8_eq(src, off, 5, "float") != 0 { return 2 }
    } else if tlen == 7 {
        if u8_eq(src, off, 7, "i64_buf") != 0 { return 6 }
        if u8_eq(src, off, 7, "f64_buf") != 0 { return 7 }
    }
    let si = cg_lookup_struct(sc, src, off, tlen)
    if si >= 0 {
        sc.meta[4] = si
        return 8
    }
    return -1
}

// Parses all `struct Name { ... }` declarations from src[start..end] into `sc`.
// Ignores non-struct lines/functions before/after structs. Returns 0 or error code > 0.
pub fn cg_parse_structs(src: u8_buf, start: int, end: int, mut sc: CodegenSchema) -> int {
    cg_schema_reset(sc)
    mut p = start

    while p < end {
        p = cg_skip_ws_and_comments(src, p, end)
        if p >= end { break }
        if p + 6 <= end && u8_eq(src, p, 6, "struct") != 0 && (p + 6 == end || cg_is_ident_ch(src[p + 6]) == 0) {
            p = cg_skip_ws_and_comments(src, p + 6, end)
            let name_start = p
            let name_end = cg_scan_ident(src, p, end)
            if name_end <= name_start { sc.meta[2] = 2; sc.meta[3] = p; return 2 }
            p = cg_skip_ws_and_comments(src, name_end, end)
            // Skip generic `<...>` declarations if user put non-struct or unsupported generic template
            if p < end && src[p] == 60 {
                let close_gt = u8_find_byte(src, p, end, 125)
                if close_gt < 0 { p = end } else { p = close_gt + 1 }
            } else if p < end && src[p] == 123 {
                let si = sc.meta[0]
                if si >= sc.max_structs { sc.meta[2] = 8; sc.meta[3] = p; return 8 }
                sc.s_name_off[si] = name_start
                sc.s_name_len[si] = name_end - name_start
                sc.s_fstart[si] = sc.meta[1]
                sc.s_fcount[si] = 0
                sc.meta[0] = si + 1
                p += 1

                while 1 {
                    p = cg_skip_ws_and_comments(src, p, end)
                    if p >= end { sc.meta[2] = 2; sc.meta[3] = p; return 2 }
                    if src[p] == 125 { p += 1; break }

                    let fn_start = p
                    let fn_end = cg_scan_ident(src, p, end)
                    if fn_end <= fn_start { sc.meta[2] = 2; sc.meta[3] = p; return 2 }
                    p = cg_skip_ws_and_comments(src, fn_end, end)
                    if p >= end || src[p] != 58 { sc.meta[2] = 2; sc.meta[3] = p; return 2 }
                    p = cg_skip_ws_and_comments(src, p + 1, end)

                    let ty_start = p
                    let ty_end = cg_scan_ident(src, p, end)
                    if ty_end <= ty_start { sc.meta[2] = 3; sc.meta[3] = p; return 3 }
                    let tk = cg_classify_type(src, ty_start, ty_end - ty_start, sc)
                    if tk < 0 { sc.meta[2] = 3; sc.meta[3] = ty_start; return 3 }

                    let fi = sc.meta[1]
                    if fi >= sc.max_fields { sc.meta[2] = 8; sc.meta[3] = fn_start; return 8 }
                    sc.f_name_off[fi] = fn_start
                    sc.f_name_len[fi] = fn_end - fn_start
                    sc.f_type_off[fi] = ty_start
                    sc.f_type_len[fi] = ty_end - ty_start
                    sc.f_kind[fi] = tk
                    sc.f_nested_s[fi] = sc.meta[4]
                    sc.meta[1] = fi + 1
                    sc.s_fcount[si] = sc.s_fcount[si] + 1

                    p = cg_skip_ws_and_comments(src, ty_end, end)
                    if p < end && src[p] == 44 { p += 1 }
                }
            } else {
                p += 1
            }
        } else {
            // Advance past current token/brace so keywords inside expressions aren't confused
            if cg_is_ident_ch(src[p]) != 0 {
                p = cg_scan_ident(src, p, end)
            } else if src[p] == 34 {
                p = cg_skip_str_lit(src, p, end)
            } else {
                p += 1
            }
        }
    }
    return 0
}

// ---------------------------------------------------------------------------
// Emitter Buffer Writer & Generic Default-Constructor Generation
// ---------------------------------------------------------------------------

struct CgOut {
    buf: u8_buf,
    // meta[0]=len, meta[1]=err
    meta: i64_buf,
    cap: int
}

pub fn cg_out_new(mut b: u8_buf, cap: int) -> CgOut {
    return CgOut { buf: b, meta: i64_buf(4), cap: cap }
}

pub fn cg_out_len(o: CgOut) -> int { return o.meta[0] }
pub fn cg_out_err(o: CgOut) -> int { return o.meta[1] }

pub fn cg_emit_str(mut o: CgOut, s: str) -> int {
    if o.meta[1] != 0 { return o.meta[1] }
    let n = len(s)
    let p = o.meta[0]
    if p + n > o.cap { o.meta[1] = 8; return 8 }
    let nw = u8_write_str(o.buf, p, s)
    o.meta[0] = p + nw
    return 0
}

pub fn cg_emit_slice(mut o: CgOut, src: u8_buf, off: int, n: int) -> int {
    if o.meta[1] != 0 { return o.meta[1] }
    let p = o.meta[0]
    if p + n > o.cap { o.meta[1] = 8; return 8 }
    if n > 0 { buf_copy(o.buf, p, src, off, n) }
    o.meta[0] = p + n
    return 0
}

pub fn cg_emit_int(mut o: CgOut, v: int) -> int {
    if o.meta[1] != 0 { return o.meta[1] }
    let p = o.meta[0]
    if p + 24 > o.cap { o.meta[1] = 8; return 8 }
    let nw = u8_write_int(o.buf, p, v)
    o.meta[0] = p + nw
    return 0
}

pub fn cg_emit_byte(mut o: CgOut, b: int) -> int {
    if o.meta[1] != 0 { return o.meta[1] }
    let p = o.meta[0]
    if p >= o.cap { o.meta[1] = 8; return 8 }
    o.buf[p] = b
    o.meta[0] = p + 1
    return 0
}

pub fn cg_emit_nl(mut o: CgOut) -> int {
    return cg_emit_byte(o, 10)
}

pub fn cg_emit_line(mut o: CgOut, s: str) -> int {
    if o.meta[1] != 0 { return o.meta[1] }
    let n = len(s)
    let p = o.meta[0]
    if p + n + 1 > o.cap { o.meta[1] = 8; return 8 }
    let nw = u8_write_str(o.buf, p, s)
    o.buf[p + nw] = 10
    o.meta[0] = p + nw + 1
    return 0
}

pub fn cg_emit_qstr_slice(mut o: CgOut, src: u8_buf, off: int, n: int) -> int {
    if o.meta[1] != 0 { return o.meta[1] }
    let p = o.meta[0]
    if p + n + 2 > o.cap { o.meta[1] = 8; return 8 }
    o.buf[p] = 34
    if n > 0 { buf_copy(o.buf, p + 1, src, off, n) }
    o.buf[p + 1 + n] = 34
    o.meta[0] = p + n + 2
    return 0
}

pub fn cg_emit_struct_name(mut o: CgOut, src: u8_buf, sc: CodegenSchema, si: int) -> int {
    return cg_emit_slice(o, src, sc.s_name_off[si], sc.s_name_len[si])
}

pub fn cg_emit_field_name(mut o: CgOut, src: u8_buf, sc: CodegenSchema, fi: int) -> int {
    return cg_emit_slice(o, src, sc.f_name_off[fi], sc.f_name_len[fi])
}

pub fn cg_emit_field_type(mut o: CgOut, src: u8_buf, sc: CodegenSchema, fi: int) -> int {
    return cg_emit_slice(o, src, sc.f_type_off[fi], sc.f_type_len[fi])
}

pub fn cg_emit_default_for(mut o: CgOut, src: u8_buf, sc: CodegenSchema, si: int) -> int {
    cg_emit_str(o, "pub fn ")
    cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_default() -> ")
    cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, " {"); cg_emit_nl(o)
    cg_emit_str(o, "    return ")
    cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, " {"); cg_emit_nl(o)

    let fs = sc.s_fstart[si]
    let fc = sc.s_fcount[si]
    mut k = 0
    while k < fc {
        let fi = fs + k
        let fk = sc.f_kind[fi]
        cg_emit_str(o, "        ")
        cg_emit_field_name(o, src, sc, fi)
        cg_emit_str(o, ": ")
        if fk == 1 { cg_emit_str(o, "0") }
        else if fk == 2 || fk == 3 { cg_emit_str(o, "0.0") }
        else if fk == 4 { cg_emit_str(o, "false") }
        else if fk == 5 { cg_emit_byte(o, 34); cg_emit_byte(o, 34) }
        else if fk == 6 { cg_emit_str(o, "i64_buf(0)") }
        else if fk == 7 { cg_emit_str(o, "f64_buf(0)") }
        else {
            cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "_default()")
        }
        if k + 1 < fc { cg_emit_str(o, ",") }
        cg_emit_nl(o)
        k += 1
    }
    cg_emit_str(o, "    }"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)
    return o.meta[1]
}

// Emits `${T}_default()` constructors for all structs in `sc` into `out[0..out_cap]`.
// Returns generated byte length >= 0 on success, or negative error code (-8 on capacity overflow).
pub fn cg_emit_defaults(src: u8_buf, sc: CodegenSchema, mut out: u8_buf, out_cap: int) -> int {
    mut o = cg_out_new(out, out_cap)
    cg_emit_str(o, "// Auto-generated by codegen")
    cg_emit_nl(o); cg_emit_nl(o)
    let ns = sc.meta[0]
    mut si = 0
    while si < ns {
        if cg_emit_default_for(o, src, sc, si) != 0 { return 0 - o.meta[1] }
        si += 1
    }
    return o.meta[0]
}
