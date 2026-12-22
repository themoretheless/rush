// serde — Pure-Rush Serialization/Deserialization Runtime Helpers & Codecs over `codegen`
//
// Builds on `codegen` (`CodegenSchema`, `CgOut`) to provide:
//   - Runtime field-presence bitmask & validation helpers (`serde_has_field`, `serde_mask_all`,
//     `serde_require_mask`, `serde_require_all`)
//   - JSON, YAML & zero-alloc cross-format codec emitters (`serde_emit_json_for`,
//     `serde_emit_yaml_for`, `serde_emit_cross_for`, `serde_emit`):
//     `${T}_default`, JSON (`_to_json`, `_to_ndjson`, `_from_json_mask`, `_from_json_into`,
//     `_from_json_tape`), YAML (`_to_yaml`, `_to_yaml_doc`, `_from_yaml_mask`,
//     `_from_yaml_into`, `_from_yaml_tape`), and Cross (`_json_to_yaml`, `_yaml_to_json`).

pub fn serde_ok() -> int { return 0 }
pub fn serde_err_cap() -> int { return -8 }
pub fn serde_err_missing_field() -> int { return -201 }

pub fn serde_flag_json() -> int { return 1 }
pub fn serde_flag_yaml() -> int { return 2 }
pub fn serde_flag_cross() -> int { return 4 }
pub fn serde_flag_all() -> int { return 7 }

// A scalar mask represents exactly the low 62 bits. Never saturate a
// larger request: the omitted fields cannot be reconstructed from a mask.
fn serde_mask_bits() -> int { return 62 }

pub fn serde_has_field(mask: int, field_idx: int) -> int {
    if mask < 0 || field_idx < 0 || field_idx >= serde_mask_bits() { return 0 }
    if ((mask >> field_idx) & 1) != 0 { return 1 }
    return 0
}

pub fn serde_mask_all(field_count: int) -> int {
    if field_count <= -1 || field_count > serde_mask_bits() { return serde_err_cap() }
    return (1 << field_count) - 1
}

pub fn serde_require_mask(got_mask: int, req_mask: int) -> int {
    if got_mask < 0 { return got_mask }
    if req_mask < 0 { return req_mask }
    if req_mask >= (1 << serde_mask_bits()) { return serde_err_cap() }
    if (got_mask & req_mask) == req_mask { return 0 }
    return serde_err_missing_field()
}

pub fn serde_require_all(got_mask: int, field_count: int) -> int {
    return serde_require_mask(got_mask, serde_mask_all(field_count))
}

// The low-level emitters share CgOut's sticky, positive error convention.
fn serde_check_mask_output(mut o: CgOut, field_count: int) -> int {
    if cg_out_err(o) == 0 && serde_mask_all(field_count) < 0 { o.meta[1] = cg_err_cap() }
    return cg_out_err(o)
}

// A duplicate key sets its bit only once. The caller validated the width.
fn serde_emit_presence_bit(mut o: CgOut, k: int) {
    cg_emit_str(o, "            if (mask & (1 << "); cg_emit_int(o, k)
    cg_emit_str(o, ")) == 0 { mask = mask + (1 << "); cg_emit_int(o, k)
    cg_emit_str(o, ") }"); cg_emit_nl(o)
}

pub fn serde_emit_json_for(mut o: CgOut, src: u8_buf, sc: CodegenSchema, si: int) -> int {
    let fs = sc.s_fstart[si]
    let fc = sc.s_fcount[si]
    if serde_check_mask_output(o, fc) != 0 { return cg_out_err(o) }

    // 1. ${T}_to_json(mut w: JsonWriter, v: ${T}) -> int
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_to_json(mut w: JsonWriter, v: "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, ") -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    let e0 = jw_begin_obj(w)"); cg_emit_nl(o)
    cg_emit_str(o, "    if e0 != 0 { return e0 }"); cg_emit_nl(o)
    mut k = 0
    while k < fc {
        let fi = fs + k
        let fk = sc.f_kind[fi]
        cg_emit_str(o, "    jw_key_raw(w, ")
        cg_emit_qstr_slice(o, src, sc.f_name_off[fi], sc.f_name_len[fi])
        cg_emit_str(o, "); ")
        if fk == 8 {
            cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "_to_json(w, v.")
        } else {
            cg_emit_str(o, "json_write_field_")
            cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "(w, v.")
        }
        cg_emit_field_name(o, src, sc, fi)
        cg_emit_str(o, ")"); cg_emit_nl(o)
        k += 1
    }
    cg_emit_str(o, "    return jw_end_obj(w)"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)

    // 2. ${T}_to_ndjson
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_to_ndjson(mut w: JsonWriter, v: "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, ") -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    let e = "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_to_json(w, v)"); cg_emit_nl(o)
    cg_emit_str(o, "    if e != 0 { return e }"); cg_emit_nl(o)
    cg_emit_str(o, "    return jw_newline(w)"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)

    // 3. ${T}_from_json_mask (length-dispatched pull decoder returning field bitmask >= 0 or -err)
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_from_json_mask(src: u8_buf, mut r: JsonReader, mut out: ")
    cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, ") -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    if jr_begin_obj(src, r) == 0 { return 0 - jr_err(r) }"); cg_emit_nl(o)
    cg_emit_str(o, "    mut first = 1"); cg_emit_nl(o)
    cg_emit_str(o, "    mut mask = 0"); cg_emit_nl(o)
    cg_emit_str(o, "    while 1 {"); cg_emit_nl(o)
    cg_emit_str(o, "        let kst = jr_next_key(src, r, first)"); cg_emit_nl(o)
    cg_emit_str(o, "        if kst < 0 { return 0 - jr_err(r) }"); cg_emit_nl(o)
    cg_emit_str(o, "        if kst == 0 { break }"); cg_emit_nl(o)
    cg_emit_str(o, "        first = 0"); cg_emit_nl(o)
    cg_emit_str(o, "        let klen = jr_last_str_len(r)"); cg_emit_nl(o)
    k = 0
    while k < fc {
        let fi = fs + k
        let fk = sc.f_kind[fi]
        let flen = sc.f_name_len[fi]
        if k == 0 { cg_emit_str(o, "        if ") } else { cg_emit_str(o, "        else if ") }
        cg_emit_str(o, "klen == "); cg_emit_int(o, flen)
        cg_emit_str(o, " && jr_key_eq(src, r, ")
        cg_emit_qstr_slice(o, src, sc.f_name_off[fi], flen)
        cg_emit_str(o, ") != 0 {"); cg_emit_nl(o)
        if fk == 8 {
            cg_emit_str(o, "            mut sub_v = "); cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "_default()"); cg_emit_nl(o)
            cg_emit_str(o, "            let serr = "); cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "_from_json_into(src, r, sub_v)"); cg_emit_nl(o)
            cg_emit_str(o, "            if serr != 0 { return 0 - serr }"); cg_emit_nl(o)
            cg_emit_str(o, "            out."); cg_emit_field_name(o, src, sc, fi)
            cg_emit_str(o, " = sub_v"); cg_emit_nl(o)
        } else {
            cg_emit_str(o, "            out."); cg_emit_field_name(o, src, sc, fi)
            cg_emit_str(o, " = json_read_field_"); cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "(src, r)"); cg_emit_nl(o)
        }
        serde_emit_presence_bit(o, k)
        cg_emit_str(o, "        }"); cg_emit_nl(o)
        k += 1
    }
    if fc > 0 { cg_emit_str(o, "        else { if jr_skip_value(src, r) == 0 { return 0 - jr_err(r) } }"); cg_emit_nl(o) }
    else { cg_emit_str(o, "        if jr_skip_value(src, r) == 0 { return 0 - jr_err(r) }"); cg_emit_nl(o) }
    cg_emit_str(o, "        if jr_err(r) != 0 { return 0 - jr_err(r) }"); cg_emit_nl(o)
    cg_emit_str(o, "    }"); cg_emit_nl(o)
    cg_emit_str(o, "    return mask"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)

    // 4. ${T}_from_json_into
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_from_json_into(src: u8_buf, mut r: JsonReader, mut out: ")
    cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, ") -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    let m = "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_from_json_mask(src, r, out)"); cg_emit_nl(o)
    cg_emit_str(o, "    if m < 0 { return 0 - m }"); cg_emit_nl(o)
    cg_emit_str(o, "    return 0"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)

    // 5. ${T}_from_json_tape (single-pass O(K) scan)
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_from_json_tape(src: u8_buf, t: JsonTape, obj_idx: int, mut out: ")
    cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, ") -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    if obj_idx < 0 || json_tape_kind(t, obj_idx) != 8 { return 9 }"); cg_emit_nl(o)
    if fc > 0 {
        cg_emit_str(o, "    let jend = t.a[obj_idx]"); cg_emit_nl(o)
        cg_emit_str(o, "    mut jcur = obj_idx + 1"); cg_emit_nl(o)
        cg_emit_str(o, "    while jcur < jend {"); cg_emit_nl(o)
        cg_emit_str(o, "        let jvi = jcur + 1"); cg_emit_nl(o)
        cg_emit_str(o, "        let jklen = t.b[jcur]"); cg_emit_nl(o)
        k = 0
        while k < fc {
            let fi = fs + k
            let fk = sc.f_kind[fi]
            let flen = sc.f_name_len[fi]
            if k == 0 { cg_emit_str(o, "        if ") } else { cg_emit_str(o, "        else if ") }
            cg_emit_str(o, "jklen == "); cg_emit_int(o, flen)
            cg_emit_str(o, " && json_tape_str_eq(src, t, jcur, ")
            cg_emit_qstr_slice(o, src, sc.f_name_off[fi], flen)
            cg_emit_str(o, ") != 0 {"); cg_emit_nl(o)
            if fk == 8 {
                cg_emit_str(o, "            mut jsub = ")
                cg_emit_field_type(o, src, sc, fi); cg_emit_str(o, "_default()"); cg_emit_nl(o)
                cg_emit_str(o, "            let jerr = "); cg_emit_field_type(o, src, sc, fi)
                cg_emit_str(o, "_from_json_tape(src, t, jvi, jsub)"); cg_emit_nl(o)
                cg_emit_str(o, "            if jerr != 0 { return jerr }"); cg_emit_nl(o)
                cg_emit_str(o, "            out."); cg_emit_field_name(o, src, sc, fi)
                cg_emit_str(o, " = jsub"); cg_emit_nl(o)
            } else {
                cg_emit_str(o, "            let bad = json_tape_check_"); cg_emit_field_type(o, src, sc, fi)
                cg_emit_str(o, "(src, t, jvi)"); cg_emit_nl(o)
                cg_emit_str(o, "            if bad != 0 { return bad }"); cg_emit_nl(o)
                cg_emit_str(o, "            out."); cg_emit_field_name(o, src, sc, fi)
                cg_emit_str(o, " = json_tape_field_"); cg_emit_field_type(o, src, sc, fi)
                cg_emit_str(o, "(src, t, jvi)"); cg_emit_nl(o)
            }
            cg_emit_str(o, "        }"); cg_emit_nl(o)
            k += 1
        }
        cg_emit_str(o, "        jcur = json_tape_next(t, jvi)"); cg_emit_nl(o)
        cg_emit_str(o, "    }"); cg_emit_nl(o)
    }
    cg_emit_str(o, "    return 0"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)
    return cg_out_err(o)
}

pub fn serde_emit_yaml_for(mut o: CgOut, src: u8_buf, sc: CodegenSchema, si: int) -> int {
    let fs = sc.s_fstart[si]
    let fc = sc.s_fcount[si]
    if serde_check_mask_output(o, fc) != 0 { return cg_out_err(o) }

    // 1. ${T}_to_yaml
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_to_yaml(mut w: YamlWriter, v: "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, ") -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    let e0 = yw_begin_map(w)"); cg_emit_nl(o)
    cg_emit_str(o, "    if e0 != 0 { return e0 }"); cg_emit_nl(o)
    mut k = 0
    while k < fc {
        let fi = fs + k
        let fk = sc.f_kind[fi]
        cg_emit_str(o, "    yw_key_raw(w, ")
        cg_emit_qstr_slice(o, src, sc.f_name_off[fi], sc.f_name_len[fi])
        cg_emit_str(o, "); ")
        if fk == 8 {
            cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "_to_yaml(w, v.")
        } else {
            cg_emit_str(o, "yaml_write_field_")
            cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "(w, v.")
        }
        cg_emit_field_name(o, src, sc, fi)
        cg_emit_str(o, ")"); cg_emit_nl(o)
        k += 1
    }
    cg_emit_str(o, "    return yw_end_map(w)"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)

    // 2. ${T}_to_yaml_doc
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_to_yaml_doc(mut w: YamlWriter, v: "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, ") -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    let ed = yw_doc_start(w)"); cg_emit_nl(o)
    cg_emit_str(o, "    if ed != 0 { return ed }"); cg_emit_nl(o)
    cg_emit_str(o, "    return "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_to_yaml(w, v)"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)

    // 3. ${T}_from_yaml_mask (length-dispatched pull decoder returning field bitmask >= 0 or -err)
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_from_yaml_mask(src: u8_buf, mut r: YamlReader, base_indent: int, mut out: ")
    cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, ") -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    mut mask = 0"); cg_emit_nl(o)
    cg_emit_str(o, "    while 1 {"); cg_emit_nl(o)
    cg_emit_str(o, "        let kst = yr_next_map_key(src, r, base_indent)"); cg_emit_nl(o)
    cg_emit_str(o, "        if kst < 0 { return 0 - yr_err(r) }"); cg_emit_nl(o)
    cg_emit_str(o, "        if kst == 0 { break }"); cg_emit_nl(o)
    cg_emit_str(o, "        let klen = yr_last_str_len(r)"); cg_emit_nl(o)
    k = 0
    while k < fc {
        let fi = fs + k
        let fk = sc.f_kind[fi]
        let flen = sc.f_name_len[fi]
        if k == 0 { cg_emit_str(o, "        if ") } else { cg_emit_str(o, "        else if ") }
        cg_emit_str(o, "klen == "); cg_emit_int(o, flen)
        cg_emit_str(o, " && yr_key_eq(src, r, ")
        cg_emit_qstr_slice(o, src, sc.f_name_off[fi], flen)
        cg_emit_str(o, ") != 0 {"); cg_emit_nl(o)
        if fk == 8 {
            cg_emit_str(o, "            if yr_at_flow_map(src, r) != 0 {"); cg_emit_nl(o)
            cg_emit_str(o, "                let ft = yr_flow_tape(src, r)"); cg_emit_nl(o)
            cg_emit_str(o, "                if yr_err(r) != 0 { return 0 - yr_err(r) }"); cg_emit_nl(o)
            cg_emit_str(o, "                mut fsub = "); cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "_default()"); cg_emit_nl(o)
            cg_emit_str(o, "                let ferr = "); cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "_from_yaml_tape(src, ft, 0, fsub)"); cg_emit_nl(o)
            cg_emit_str(o, "                if ferr != 0 { return 0 - ferr }"); cg_emit_nl(o)
            cg_emit_str(o, "                out."); cg_emit_field_name(o, src, sc, fi)
            cg_emit_str(o, " = fsub"); cg_emit_nl(o)
            cg_emit_str(o, "            } else {"); cg_emit_nl(o)
            cg_emit_str(o, "            let cind = yr_enter_block_child(src, r, base_indent)"); cg_emit_nl(o)
            cg_emit_str(o, "            if cind >= 0 {"); cg_emit_nl(o)
            cg_emit_str(o, "                mut ysub = "); cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "_default()"); cg_emit_nl(o)
            cg_emit_str(o, "                let yerr = "); cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "_from_yaml_into(src, r, cind, ysub)"); cg_emit_nl(o)
            cg_emit_str(o, "                if yerr != 0 { return 0 - yerr }"); cg_emit_nl(o)
            cg_emit_str(o, "                out."); cg_emit_field_name(o, src, sc, fi)
            cg_emit_str(o, " = ysub"); cg_emit_nl(o)
            cg_emit_str(o, "            }"); cg_emit_nl(o)
            cg_emit_str(o, "            }"); cg_emit_nl(o)
        } else {
            cg_emit_str(o, "            out."); cg_emit_field_name(o, src, sc, fi)
            cg_emit_str(o, " = yaml_read_field_"); cg_emit_field_type(o, src, sc, fi)
            cg_emit_str(o, "(src, r, base_indent)"); cg_emit_nl(o)
        }
        serde_emit_presence_bit(o, k)
        cg_emit_str(o, "        }"); cg_emit_nl(o)
        k += 1
    }
    if fc > 0 { cg_emit_str(o, "        else { if yr_skip_value(src, r, base_indent) == 0 { return 0 - yr_err(r) } }"); cg_emit_nl(o) }
    else { cg_emit_str(o, "        if yr_skip_value(src, r, base_indent) == 0 { return 0 - yr_err(r) }"); cg_emit_nl(o) }
    cg_emit_str(o, "        if yr_err(r) != 0 { return 0 - yr_err(r) }"); cg_emit_nl(o)
    cg_emit_str(o, "    }"); cg_emit_nl(o)
    cg_emit_str(o, "    return mask"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)

    // 4. ${T}_from_yaml_into
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_from_yaml_into(src: u8_buf, mut r: YamlReader, base_indent: int, mut out: ")
    cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, ") -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    let m = "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_from_yaml_mask(src, r, base_indent, out)"); cg_emit_nl(o)
    cg_emit_str(o, "    if m < 0 { return 0 - m }"); cg_emit_nl(o)
    cg_emit_str(o, "    return 0"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)

    // 5. ${T}_from_yaml_tape (single-pass O(K) scan)
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_from_yaml_tape(src: u8_buf, t: YamlTape, map_idx0: int, mut out: ")
    cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, ") -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    let map_idx = yaml_tape_resolve(t, map_idx0)"); cg_emit_nl(o)
    cg_emit_str(o, "    if map_idx < 0 || yaml_tape_kind(t, map_idx) != 8 { return 9 }"); cg_emit_nl(o)
    if fc > 0 {
        cg_emit_str(o, "    let yend = t.a[map_idx]"); cg_emit_nl(o)
        cg_emit_str(o, "    mut ycur = map_idx + 1"); cg_emit_nl(o)
        cg_emit_str(o, "    while ycur < yend {"); cg_emit_nl(o)
        cg_emit_str(o, "        let yvi = yaml_tape_resolve(t, ycur + 1)"); cg_emit_nl(o)
        cg_emit_str(o, "        let ykr = yaml_tape_resolve(t, ycur)"); cg_emit_nl(o)
        cg_emit_str(o, "        let yklen = t.b[ykr]"); cg_emit_nl(o)
        k = 0
        while k < fc {
            let fi = fs + k
            let fk = sc.f_kind[fi]
            let flen = sc.f_name_len[fi]
            if k == 0 { cg_emit_str(o, "        if ") } else { cg_emit_str(o, "        else if ") }
            cg_emit_str(o, "yklen == "); cg_emit_int(o, flen)
            cg_emit_str(o, " && yaml_tape_str_eq(src, t, ykr, ")
            cg_emit_qstr_slice(o, src, sc.f_name_off[fi], flen)
            cg_emit_str(o, ") != 0 {"); cg_emit_nl(o)
            if fk == 8 {
                cg_emit_str(o, "            mut ytsub = ")
                cg_emit_field_type(o, src, sc, fi); cg_emit_str(o, "_default()"); cg_emit_nl(o)
                cg_emit_str(o, "            let yterr = "); cg_emit_field_type(o, src, sc, fi)
                cg_emit_str(o, "_from_yaml_tape(src, t, yvi, ytsub)"); cg_emit_nl(o)
                cg_emit_str(o, "            if yterr != 0 { return yterr }"); cg_emit_nl(o)
                cg_emit_str(o, "            out."); cg_emit_field_name(o, src, sc, fi)
                cg_emit_str(o, " = ytsub"); cg_emit_nl(o)
            } else {
                cg_emit_str(o, "            let bad = yaml_tape_check_"); cg_emit_field_type(o, src, sc, fi)
                cg_emit_str(o, "(src, t, yvi)"); cg_emit_nl(o)
                cg_emit_str(o, "            if bad != 0 { return bad }"); cg_emit_nl(o)
                cg_emit_str(o, "            out."); cg_emit_field_name(o, src, sc, fi)
                cg_emit_str(o, " = yaml_tape_field_"); cg_emit_field_type(o, src, sc, fi)
                cg_emit_str(o, "(src, t, yvi)"); cg_emit_nl(o)
            }
            cg_emit_str(o, "        }"); cg_emit_nl(o)
            k += 1
        }
        cg_emit_str(o, "        ycur = yaml_tape_next(t, ycur + 1)"); cg_emit_nl(o)
        cg_emit_str(o, "    }"); cg_emit_nl(o)
    }
    cg_emit_str(o, "    return 0"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)
    return cg_out_err(o)
}

pub fn serde_emit_cross_for(mut o: CgOut, src: u8_buf, sc: CodegenSchema, si: int) -> int {
    if serde_check_mask_output(o, sc.s_fcount[si]) != 0 { return cg_out_err(o) }
    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_json_to_yaml(src: u8_buf, start: int, end: int, mut r: JsonReader, mut w: YamlWriter) -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    jr_reset(r, start, end)"); cg_emit_nl(o)
    cg_emit_str(o, "    mut tmp = "); cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, "_default()"); cg_emit_nl(o)
    cg_emit_str(o, "    let err = "); cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, "_from_json_into(src, r, tmp)"); cg_emit_nl(o)
    cg_emit_str(o, "    if err != 0 { return err }"); cg_emit_nl(o)
    cg_emit_str(o, "    return "); cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, "_to_yaml_doc(w, tmp)"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)

    cg_emit_str(o, "pub fn "); cg_emit_struct_name(o, src, sc, si)
    cg_emit_str(o, "_yaml_to_json(src: u8_buf, start: int, end: int, mut r: YamlReader, mut w: JsonWriter) -> int {"); cg_emit_nl(o)
    cg_emit_str(o, "    yr_reset(r, start, end)"); cg_emit_nl(o)
    cg_emit_str(o, "    yr_skip_doc_start(src, r)"); cg_emit_nl(o)
    cg_emit_str(o, "    mut tmp = "); cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, "_default()"); cg_emit_nl(o)
    cg_emit_str(o, "    let err = "); cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, "_from_yaml_into(src, r, 0, tmp)"); cg_emit_nl(o)
    cg_emit_str(o, "    if err != 0 { return err }"); cg_emit_nl(o)
    cg_emit_str(o, "    return "); cg_emit_struct_name(o, src, sc, si); cg_emit_str(o, "_to_json(w, tmp)"); cg_emit_nl(o)
    cg_emit_str(o, "}"); cg_emit_nl(o); cg_emit_nl(o)
    return cg_out_err(o)
}

// Generates Rush serde source code for all structs in `sc` into `out[0..out_cap]`.
// Returns generated byte length >= 0 on success, or negative error code (-8 on capacity overflow).
pub fn serde_emit(
    src: u8_buf,
    sc: CodegenSchema,
    mut out: u8_buf,
    out_cap: int,
    flags: int
) -> int {
    // Check the entire schema before allocating CgOut or writing its header.
    let ns = cg_schema_structs(sc)
    mut si = 0
    while si < ns {
        if serde_mask_all(sc.s_fcount[si]) < 0 { return serde_err_cap() }
        si += 1
    }

    mut o = cg_out_new(out, out_cap)
    cg_emit_str(o, "// Auto-generated by serde (via codegen) — zero-allocation length-dispatched Rush JSON/YAML codecs")
    cg_emit_nl(o); cg_emit_nl(o)

    let do_json = (flags & 1) != 0
    let do_yaml = (flags & 2) != 0
    let do_cross = (flags & 4) != 0 && do_json && do_yaml

    si = 0
    while si < ns {
        if cg_emit_default_for(o, src, sc, si) != 0 { return 0 - cg_out_err(o) }
        if do_json {
            if serde_emit_json_for(o, src, sc, si) != 0 { return 0 - cg_out_err(o) }
        }
        if do_yaml {
            if serde_emit_yaml_for(o, src, sc, si) != 0 { return 0 - cg_out_err(o) }
        }
        if do_cross {
            if serde_emit_cross_for(o, src, sc, si) != 0 { return 0 - cg_out_err(o) }
        }
        si += 1
    }
    return cg_out_len(o)
}
