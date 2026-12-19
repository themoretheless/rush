// Pure.DI directive & Rush declaration parser (two-pass autowiring).
//
// Supported directives (anywhere in file as `// @di ...` comments):
//   // @di composition <Name> [extends <Base>]
//   // @di arg <name>: <Type> [tag "<tag>"]
//   // @di bind <Contract> [-> <Impl>] [transient|scoped|singleton|disposable|threadsafe]... [via <fn>] [tag "<tag>"]
//   // @di override <Contract> [-> <Impl>] [transient|scoped|singleton|disposable|threadsafe]... [via <fn>] [tag "<tag>"]
//   // @di inject <Owner>.<field> tag "<tag>"
//   // @di root <name>: <Contract> [tag "<tag>"]
//   // @di scoped_root <name>: <Contract> [tag "<tag>"]

struct _DiCompTable {
    name_off: i64_buf,
    name_len: i64_buf,
    base_off: i64_buf,
    base_len: i64_buf,
    // meta[0] = n_comps
    meta: i64_buf,
    max_comps: int
}

struct _DiDirLines {
    comp_idx: i64_buf,
    p_start: i64_buf,
    p_end: i64_buf,
    // meta[0] = n_lines
    meta: i64_buf,
    max_lines: int
}

struct _DiDeclTable {
    s_name_off: i64_buf,
    s_name_len: i64_buf,
    s_fstart: i64_buf,
    s_fcount: i64_buf,

    sf_name_off: i64_buf,
    sf_name_len: i64_buf,
    sf_ty_off: i64_buf,
    sf_ty_len: i64_buf,

    fn_name_off: i64_buf,
    fn_name_len: i64_buf,
    fn_pstart: i64_buf,
    fn_pcount: i64_buf,

    fp_name_off: i64_buf,
    fp_name_len: i64_buf,
    fp_ty_off: i64_buf,
    fp_ty_len: i64_buf,

    // meta: 0=n_structs, 1=n_sfields, 2=n_fns, 3=n_fparams
    meta: i64_buf,
    max_structs: int,
    max_sfields: int,
    max_fns: int,
    max_fparams: int
}

fn _di_is_hspace(c: int) -> int {
    if c == 32 || c == 9 { return 1 }
    return 0
}

fn _di_skip_hs(src: u8_buf, p0: int, end: int) -> int {
    mut p = p0
    while p < end && _di_is_hspace(src[p]) != 0 { p += 1 }
    return p
}

// Parses a Rush type expression starting at src[p0..end]:
//   [dyn <ws>] Ident [<...>] [[]]
// Writes out[0] = start, out[1] = end. Returns 1 on success, 0 on failure.
fn _di_scan_type(src: u8_buf, p0: int, end: int, mut out: i64_buf) -> int {
    mut p = _di_skip_hs(src, p0, end)
    if p >= end { return 0 }
    let t_start = p
    let w_end = cg_scan_ident(src, p, end)
    if w_end <= p { return 0 }

    if u8_eq(src, p, w_end - p, "dyn") != 0 {
        p = _di_skip_hs(src, w_end, end)
        let n_end = cg_scan_ident(src, p, end)
        if n_end <= p { return 0 }
        p = n_end
    } else {
        p = w_end
    }

    // Optional generic args `<...>`
    if p < end && src[p] == 60 {
        mut depth = 1
        p += 1
        while p < end && depth > 0 {
            if src[p] == 60 { depth += 1 }
            else if src[p] == 62 { depth -= 1 }
            p += 1
        }
        if depth != 0 { return 0 }
    }

    // Optional array suffix `[]`
    while p + 1 < end && src[p] == 91 && src[p + 1] == 93 {
        p += 2
    }

    out[0] = t_start
    out[1] = p
    return 1
}

// Parses a quoted tag `"..."` after `tag`. Writes out[0]=off, out[1]=len.
// Returns updated cursor >= 0, or -1 on syntax error.
fn _di_parse_tag_val(src: u8_buf, p0: int, end: int, mut out: i64_buf) -> int {
    let p = _di_skip_hs(src, p0, end)
    if p >= end || src[p] != 34 { return -1 }
    let close_q = cg_skip_str_lit(src, p, end)
    if close_q <= p + 1 || src[close_q - 1] != 34 { return -1 }
    out[0] = p + 1
    out[1] = close_q - 1 - (p + 1)
    return close_q
}

fn _di_parse_directive_line(src: u8_buf, p0: int, line_end: int, mut sp: DiSpec, mut t_out: i64_buf, mut g_out: i64_buf, mut sl: i64_buf) -> int {
    mut p = _di_skip_hs(src, p0, line_end)
    if p >= line_end { return 0 }
    let kw_start = p
    let kw_end = cg_scan_ident(src, p, line_end)
    if kw_end <= kw_start { return di_set_err(sp, 2, -1, p) }
    let kw_len = kw_end - kw_start
    p = _di_skip_hs(src, kw_end, line_end)

    // 1. composition <Name> [extends <Base>] (handled during Pass 1 comp table build)
    if u8_eq(src, kw_start, kw_len, "composition") != 0 {
        let n_end = cg_scan_ident(src, p, line_end)
        if n_end <= p { return di_set_err(sp, 2, -1, p) }
        return di_set_composition_slice(sp, src, p, n_end - p)
    }

    // 2. arg <name>: <Type> [tag "<tag>"]
    if u8_eq(src, kw_start, kw_len, "arg") != 0 {
        let n_start = p
        let n_end = cg_scan_ident(src, p, line_end)
        if n_end <= n_start { return di_set_err(sp, 2, -1, p) }
        p = _di_skip_hs(src, n_end, line_end)
        if p >= line_end || src[p] != 58 { return di_set_err(sp, 2, -1, p) }
        p = _di_skip_hs(src, p + 1, line_end)
        if _di_scan_type(src, p, line_end, t_out) == 0 { return di_set_err(sp, 2, -1, p) }
        p = _di_skip_hs(src, t_out[1], line_end)
        mut g_off = 0
        mut g_len = 0
        if p < line_end {
            let opt_end = cg_scan_ident(src, p, line_end)
            if opt_end > p && u8_eq(src, p, opt_end - p, "tag") != 0 {
                let np = _di_parse_tag_val(src, opt_end, line_end, g_out)
                if np < 0 { return di_set_err(sp, 2, -1, opt_end) }
                g_off = g_out[0]
                g_len = g_out[1]
                p = _di_skip_hs(src, np, line_end)
            } else {
                return di_set_err(sp, 2, -1, p)
            }
        }
        if p < line_end { return di_set_err(sp, 2, -1, p) }
        sl[0] = n_start; sl[1] = n_end - n_start
        sl[2] = t_out[0]; sl[3] = t_out[1] - t_out[0]
        sl[4] = g_off; sl[5] = g_len
        let ai = di_add_arg_slices(sp, src, sl)
        if ai < 0 { return 0 - ai }
        return 0
    }

    // 3. inject <Owner>.<field> tag "<tag>"
    if u8_eq(src, kw_start, kw_len, "inject") != 0 {
        let o_start = p
        let o_end = cg_scan_ident(src, p, line_end)
        if o_end <= o_start { return di_set_err(sp, 2, -1, p) }
        p = _di_skip_hs(src, o_end, line_end)
        if p >= line_end || src[p] != 46 { return di_set_err(sp, 2, -1, p) }
        p = _di_skip_hs(src, p + 1, line_end)
        let f_start = p
        let f_end = cg_scan_ident(src, p, line_end)
        if f_end <= f_start { return di_set_err(sp, 2, -1, p) }
        p = _di_skip_hs(src, f_end, line_end)
        let tkw_end = cg_scan_ident(src, p, line_end)
        if tkw_end <= p || u8_eq(src, p, tkw_end - p, "tag") == 0 {
            return di_set_err(sp, 2, -1, p)
        }
        let np = _di_parse_tag_val(src, tkw_end, line_end, g_out)
        if np < 0 { return di_set_err(sp, 2, -1, tkw_end) }
        if _di_skip_hs(src, np, line_end) < line_end { return di_set_err(sp, 2, -1, np) }
        let ii = di_add_inject_slices(sp, src, o_start, o_end - o_start, f_start, f_end - f_start, g_out[0], g_out[1])
        if ii < 0 { return 0 - ii }
        return 0
    }

    // 4. root / scoped_root <name>: <Contract> [tag "<tag>"]
    mut is_scoped_root = -1
    if u8_eq(src, kw_start, kw_len, "root") != 0 { is_scoped_root = 0 }
    else if u8_eq(src, kw_start, kw_len, "scoped_root") != 0 { is_scoped_root = 1 }
    if is_scoped_root >= 0 {
        let n_start = p
        let n_end = cg_scan_ident(src, p, line_end)
        if n_end <= n_start { return di_set_err(sp, 2, -1, p) }
        p = _di_skip_hs(src, n_end, line_end)
        if p >= line_end || src[p] != 58 { return di_set_err(sp, 2, -1, p) }
        p = _di_skip_hs(src, p + 1, line_end)
        if _di_scan_type(src, p, line_end, t_out) == 0 { return di_set_err(sp, 2, -1, p) }
        p = _di_skip_hs(src, t_out[1], line_end)
        mut g_off = 0
        mut g_len = 0
        if p < line_end {
            let opt_end = cg_scan_ident(src, p, line_end)
            if opt_end > p && u8_eq(src, p, opt_end - p, "tag") != 0 {
                let np = _di_parse_tag_val(src, opt_end, line_end, g_out)
                if np < 0 { return di_set_err(sp, 2, -1, opt_end) }
                g_off = g_out[0]
                g_len = g_out[1]
                p = _di_skip_hs(src, np, line_end)
            } else {
                return di_set_err(sp, 2, -1, p)
            }
        }
        if p < line_end { return di_set_err(sp, 2, -1, p) }
        sl[0] = n_start; sl[1] = n_end - n_start
        sl[2] = t_out[0]; sl[3] = t_out[1] - t_out[0]
        sl[4] = g_off; sl[5] = g_len
        let ri = di_add_root_slices(sp, src, sl, is_scoped_root)
        if ri < 0 { return 0 - ri }
        return 0
    }

    // 5. bind / override <Contract> [-> <Impl>] [<opts>] [via <factory>] [tag "<tag>"]
    mut is_override = -1
    if u8_eq(src, kw_start, kw_len, "bind") != 0 { is_override = 0 }
    else if u8_eq(src, kw_start, kw_len, "override") != 0 { is_override = 1 }
    if is_override >= 0 {
        if _di_scan_type(src, p, line_end, t_out) == 0 { return di_set_err(sp, 2, -1, p) }
        let c_off = t_out[0]
        let c_len = t_out[1] - t_out[0]
        p = _di_skip_hs(src, t_out[1], line_end)

        mut i_off = 0
        mut i_len = 0
        if p + 1 < line_end && src[p] == 45 && src[p + 1] == 62 {
            p = _di_skip_hs(src, p + 2, line_end)
            if _di_scan_type(src, p, line_end, t_out) == 0 { return di_set_err(sp, 2, -1, p) }
            i_off = t_out[0]
            i_len = t_out[1] - t_out[0]
            p = _di_skip_hs(src, t_out[1], line_end)
        }

        mut lifetime = di_transient()
        mut flags = 0
        mut f_off = 0
        mut f_len = 0
        mut g_off = 0
        mut g_len = 0

        while p < line_end {
            if src[p] == 44 {
                p = _di_skip_hs(src, p + 1, line_end)
                if p >= line_end { break }
            }
            let o_start = p
            let o_end = cg_scan_ident(src, p, line_end)
            if o_end <= o_start { return di_set_err(sp, 2, -1, p) }
            let o_len = o_end - o_start
            if u8_eq(src, o_start, o_len, "transient") != 0 { lifetime = di_transient(); p = o_end }
            else if u8_eq(src, o_start, o_len, "scoped") != 0 { lifetime = di_scoped(); p = o_end }
            else if u8_eq(src, o_start, o_len, "singleton") != 0 { lifetime = di_singleton(); p = o_end }
            else if u8_eq(src, o_start, o_len, "disposable") != 0 { flags |= di_flag_disposable(); p = o_end }
            else if u8_eq(src, o_start, o_len, "threadsafe") != 0 { flags |= di_flag_threadsafe(); p = o_end }
            else if u8_eq(src, o_start, o_len, "via") != 0 {
                let fp = _di_skip_hs(src, o_end, line_end)
                let fn_end = cg_scan_ident(src, fp, line_end)
                if fn_end <= fp { return di_set_err(sp, 2, -1, fp) }
                f_off = fp
                f_len = fn_end - fp
                p = fn_end
            } else if u8_eq(src, o_start, o_len, "tag") != 0 {
                let np = _di_parse_tag_val(src, o_end, line_end, g_out)
                if np < 0 { return di_set_err(sp, 2, -1, o_end) }
                g_off = g_out[0]
                g_len = g_out[1]
                p = np
            } else {
                return di_set_err(sp, 2, -1, o_start)
            }
            p = _di_skip_hs(src, p, line_end)
        }

        sl[0] = c_off; sl[1] = c_len
        sl[2] = i_off; sl[3] = i_len
        sl[4] = lifetime; sl[5] = flags
        sl[6] = f_off; sl[7] = f_len
        sl[8] = g_off; sl[9] = g_len
        mut bi = 0
        if is_override != 0 {
            bi = di_override_slices(sp, src, sl)
        } else {
            bi = di_bind_slices(sp, src, sl)
        }
        if bi < 0 { return 0 - bi }
        return 0
    }

    return di_set_err(sp, 2, -1, kw_start)
}

fn _di_parse_struct_decl(src: u8_buf, p0: int, end: int, mut dt: _DiDeclTable, mut t_out: i64_buf) -> int {
    mut p = cg_skip_ws_and_comments(src, p0, end)
    let n_start = p
    let n_end = cg_scan_ident(src, p, end)
    if n_end <= n_start { return p0 }
    p = cg_skip_ws_and_comments(src, n_end, end)
    // Skip generic struct declarations `<T>`
    if p < end && src[p] == 60 { return p }
    if p >= end || src[p] != 123 { return p }
    let si = dt.meta[0]
    if si >= dt.max_structs { return -1 }
    dt.s_name_off[si] = n_start
    dt.s_name_len[si] = n_end - n_start
    dt.s_fstart[si] = dt.meta[1]
    dt.s_fcount[si] = 0
    dt.meta[0] = si + 1
    p += 1

    while p < end {
        p = cg_skip_ws_and_comments(src, p, end)
        if p >= end { return end }
        if src[p] == 125 { return p + 1 }

        mut fn_start = p
        mut fn_end = cg_scan_ident(src, p, end)
        if fn_end <= fn_start { p += 1; continue }
        // Skip optional `pub` / `readonly` field modifiers
        while u8_eq(src, fn_start, fn_end - fn_start, "pub") != 0 || u8_eq(src, fn_start, fn_end - fn_start, "readonly") != 0 {
            p = cg_skip_ws_and_comments(src, fn_end, end)
            fn_start = p
            fn_end = cg_scan_ident(src, p, end)
            if fn_end <= fn_start { break }
        }
        p = cg_skip_ws_and_comments(src, fn_end, end)
        if p >= end || src[p] != 58 { continue }
        p = cg_skip_ws_and_comments(src, p + 1, end)
        if _di_scan_type(src, p, end, t_out) == 0 { continue }

        let fi = dt.meta[1]
        if fi >= dt.max_sfields { return -1 }
        dt.sf_name_off[fi] = fn_start
        dt.sf_name_len[fi] = fn_end - fn_start
        dt.sf_ty_off[fi] = t_out[0]
        dt.sf_ty_len[fi] = t_out[1] - t_out[0]
        dt.meta[1] = fi + 1
        dt.s_fcount[si] = dt.s_fcount[si] + 1

        p = cg_skip_ws_and_comments(src, t_out[1], end)
        if p < end && src[p] == 44 { p += 1 }
    }
    return p
}

fn _di_parse_fn_decl(src: u8_buf, p0: int, end: int, mut dt: _DiDeclTable, mut t_out: i64_buf) -> int {
    mut p = cg_skip_ws_and_comments(src, p0, end)
    let n_start = p
    let n_end = cg_scan_ident(src, p, end)
    if n_end <= n_start { return p0 }
    p = cg_skip_ws_and_comments(src, n_end, end)
    // Skip generic functions `<T>`
    if p < end && src[p] == 60 { return p }
    if p >= end || src[p] != 40 { return p }

    let fi = dt.meta[2]
    if fi >= dt.max_fns { return -1 }
    dt.fn_name_off[fi] = n_start
    dt.fn_name_len[fi] = n_end - n_start
    dt.fn_pstart[fi] = dt.meta[3]
    dt.fn_pcount[fi] = 0
    dt.meta[2] = fi + 1
    p += 1

    while p < end {
        p = cg_skip_ws_and_comments(src, p, end)
        if p >= end { return end }
        if src[p] == 41 { return p + 1 }

        mut pn_start = p
        mut pn_end = cg_scan_ident(src, p, end)
        if pn_end <= pn_start { p += 1; continue }
        if u8_eq(src, pn_start, pn_end - pn_start, "mut") != 0 {
            p = cg_skip_ws_and_comments(src, pn_end, end)
            pn_start = p
            pn_end = cg_scan_ident(src, p, end)
            if pn_end <= pn_start { continue }
        }
        p = cg_skip_ws_and_comments(src, pn_end, end)
        if p >= end || src[p] != 58 {
            if p < end && src[p] == 44 { p += 1 }
            continue
        }
        p = cg_skip_ws_and_comments(src, p + 1, end)
        if _di_scan_type(src, p, end, t_out) == 0 { continue }

        let pi = dt.meta[3]
        if pi >= dt.max_fparams { return -1 }
        dt.fp_name_off[pi] = pn_start
        dt.fp_name_len[pi] = pn_end - pn_start
        dt.fp_ty_off[pi] = t_out[0]
        dt.fp_ty_len[pi] = t_out[1] - t_out[0]
        dt.meta[3] = pi + 1
        dt.fn_pcount[fi] = dt.fn_pcount[fi] + 1

        p = cg_skip_ws_and_comments(src, t_out[1], end)
        if p < end && src[p] == 44 { p += 1 }
    }
    return p
}

fn _di_find_struct(dt: _DiDeclTable, src: u8_buf, needle: u8_buf, off: int, nlen: int) -> int {
    let n = dt.meta[0]
    mut i = 0
    while i < n {
        if di_bytes_eq(src, dt.s_name_off[i], dt.s_name_len[i], needle, off, nlen) != 0 {
            return i
        }
        i += 1
    }
    return -1
}

fn _di_find_fn(dt: _DiDeclTable, src: u8_buf, needle: u8_buf, off: int, nlen: int) -> int {
    let n = dt.meta[2]
    mut i = 0
    while i < n {
        if di_bytes_eq(src, dt.fn_name_off[i], dt.fn_name_len[i], needle, off, nlen) != 0 {
            return i
        }
        i += 1
    }
    return -1
}

fn _di_find_inject_tag(
    sp: DiSpec,
    o_off: int, o_len: int,
    f_src: u8_buf, f_off: int, f_len: int,
    mut out: i64_buf
) -> int {
    let n = sp.meta[4]
    mut i = 0
    while i < n {
        if di_pool_eq(sp, sp.injs.owner_off[i], sp.injs.owner_len[i], o_off, o_len) != 0 &&
           di_bytes_eq(sp.pool, sp.injs.field_off[i], sp.injs.field_len[i], f_src, f_off, f_len) != 0 {
            out[0] = sp.injs.tag_off[i]
            out[1] = sp.injs.tag_len[i]
            return 1
        }
        i += 1
    }
    out[0] = 0
    out[1] = 0
    return 0
}

fn _di_find_comp(ct: _DiCompTable, src: u8_buf, needle: u8_buf, off: int, nlen: int) -> int {
    let nc = ct.meta[0]
    mut i = 0
    while i < nc {
        if di_bytes_eq(src, ct.name_off[i], ct.name_len[i], needle, off, nlen) != 0 {
            return i
        }
        i += 1
    }
    return -1
}

fn _di_wire_struct_deps(mut sp: DiSpec, dt: _DiDeclTable, src: u8_buf, bi: int, si: int, mut tag_out: i64_buf, mut dsl: i64_buf) -> int {
    let i_off = sp.binds.impl_off[bi]
    let i_len = sp.binds.impl_len[bi]
    let fs = dt.s_fstart[si]
    let fc = dt.s_fcount[si]
    mut k = 0
    while k < fc {
        let sfi = fs + k
        let _ft = _di_find_inject_tag(sp, i_off, i_len, src, dt.sf_name_off[sfi], dt.sf_name_len[sfi], tag_out)
        dsl[0] = dt.sf_name_off[sfi]; dsl[1] = dt.sf_name_len[sfi]
        dsl[2] = dt.sf_ty_off[sfi]; dsl[3] = dt.sf_ty_len[sfi]
        dsl[4] = tag_out[0]; dsl[5] = tag_out[1]
        let rc = di_bind_add_dep_slices(sp, bi, src, dsl)
        if rc < 0 { return 0 - rc }
        k += 1
    }
    return 0
}

fn _di_has_target(sp: DiSpec, c_off: int, c_len: int, t_off: int, t_len: int) -> int {
    let na = sp.meta[0]
    mut ai = 0
    while ai < na {
        if di_pool_eq(sp, sp.args.ty_off[ai], sp.args.ty_len[ai], c_off, c_len) != 0 &&
           di_pool_eq(sp, sp.args.tag_off[ai], sp.args.tag_len[ai], t_off, t_len) != 0 {
            return 1
        }
        ai += 1
    }
    if di_find_binding(sp, c_off, c_len, t_off, t_len) >= 0 { return 1 }
    return 0
}

// Auto-binds an untagged concrete struct as `transient` if not explicitly bound/arg'd.
// Returns 1 if a new binding was added, 0 if skipped, or negative error code on failure.
fn _di_try_autobind(
    mut sp: DiSpec,
    dt: _DiDeclTable,
    src: u8_buf,
    c_off: int, c_len: int,
    t_len: int,
    mut bsl: i64_buf,
    mut tag_out: i64_buf
) -> int {
    if t_len != 0 { return 0 }
    if _di_has_target(sp, c_off, c_len, 0, 0) != 0 { return 0 }
    let si = _di_find_struct(dt, src, sp.pool, c_off, c_len)
    if si < 0 { return 0 }
    bsl[0] = dt.s_name_off[si]; bsl[1] = dt.s_name_len[si]
    bsl[2] = 0; bsl[3] = 0
    bsl[4] = di_transient(); bsl[5] = 0
    bsl[6] = 0; bsl[7] = 0
    bsl[8] = 0; bsl[9] = 0
    let bi = di_bind_slices(sp, src, bsl)
    if bi < 0 { return bi }
    let werr = _di_wire_struct_deps(sp, dt, src, bi, si, tag_out, bsl)
    if werr != 0 { return 0 - werr }
    return 1
}

// Parses `// @di ...` directives (supporting multiple compositions with `extends`/`override`),
// top-level Rush `struct`/`fn` declarations, autowiring, and concrete-struct auto-binding.
// If `target_comp` is empty, selects the last declared composition.
pub fn di_parse_named(src: u8_buf, start: int, end: int, target_comp: str, mut sp: DiSpec) -> int {
    di_spec_reset(sp)
    mut dt = _DiDeclTable {
        s_name_off: i64_buf(sp.max_bindings * 2 + 16),
        s_name_len: i64_buf(sp.max_bindings * 2 + 16),
        s_fstart: i64_buf(sp.max_bindings * 2 + 16),
        s_fcount: i64_buf(sp.max_bindings * 2 + 16),
        sf_name_off: i64_buf(sp.max_deps * 2 + 32),
        sf_name_len: i64_buf(sp.max_deps * 2 + 32),
        sf_ty_off: i64_buf(sp.max_deps * 2 + 32),
        sf_ty_len: i64_buf(sp.max_deps * 2 + 32),
        fn_name_off: i64_buf(sp.max_bindings * 2 + 16),
        fn_name_len: i64_buf(sp.max_bindings * 2 + 16),
        fn_pstart: i64_buf(sp.max_bindings * 2 + 16),
        fn_pcount: i64_buf(sp.max_bindings * 2 + 16),
        fp_name_off: i64_buf(sp.max_deps * 2 + 32),
        fp_name_len: i64_buf(sp.max_deps * 2 + 32),
        fp_ty_off: i64_buf(sp.max_deps * 2 + 32),
        fp_ty_len: i64_buf(sp.max_deps * 2 + 32),
        meta: i64_buf(8),
        max_structs: sp.max_bindings * 2 + 16,
        max_sfields: sp.max_deps * 2 + 32,
        max_fns: sp.max_bindings * 2 + 16,
        max_fparams: sp.max_deps * 2 + 32
    }
    mut ct = _DiCompTable {
        name_off: i64_buf(32),
        name_len: i64_buf(32),
        base_off: i64_buf(32),
        base_len: i64_buf(32),
        meta: i64_buf(4),
        max_comps: 32
    }
    mut dl = _DiDirLines {
        comp_idx: i64_buf(1024),
        p_start: i64_buf(1024),
        p_end: i64_buf(1024),
        meta: i64_buf(4),
        max_lines: 1024
    }

    mut t_out = i64_buf(4)
    mut g_out = i64_buf(4)
    mut sl = i64_buf(12)

    // Pass 1: record compositions, directive lines, and top-level structs & functions
    mut cur_comp = -1
    mut p = start
    mut depth = 0
    while p < end {
        let c = src[p]
        if c == 47 && p + 1 < end && src[p + 1] == 47 {
            mut nl = u8_find_byte(src, p + 2, end, 10)
            if nl < 0 { nl = end }
            mut line_end = nl
            if line_end > p && src[line_end - 1] == 13 { line_end -= 1 }
            let cp = _di_skip_hs(src, p + 2, line_end)
            if cp + 3 <= line_end && u8_eq(src, cp, 3, "@di") != 0 &&
               (cp + 3 == line_end || _di_is_hspace(src[cp + 3]) != 0) {
                let d0 = _di_skip_hs(src, cp + 3, line_end)
                let kw_end = cg_scan_ident(src, d0, line_end)
                if kw_end > d0 && u8_eq(src, d0, kw_end - d0, "composition") != 0 {
                    let np = _di_skip_hs(src, kw_end, line_end)
                    let n_end = cg_scan_ident(src, np, line_end)
                    if n_end <= np { return di_set_err(sp, 2, -1, np) }
                    mut b_off = 0
                    mut b_len = 0
                    let ep = _di_skip_hs(src, n_end, line_end)
                    if ep < line_end {
                        let ekw_end = cg_scan_ident(src, ep, line_end)
                        if ekw_end <= ep || u8_eq(src, ep, ekw_end - ep, "extends") == 0 {
                            return di_set_err(sp, 2, -1, ep)
                        }
                        let bp = _di_skip_hs(src, ekw_end, line_end)
                        let b_end = cg_scan_ident(src, bp, line_end)
                        if b_end <= bp { return di_set_err(sp, 2, -1, bp) }
                        b_off = bp
                        b_len = b_end - bp
                        if _di_skip_hs(src, b_end, line_end) < line_end {
                            return di_set_err(sp, 2, -1, b_end)
                        }
                    }
                    let ci = ct.meta[0]
                    if ci >= ct.max_comps { return di_set_err(sp, 8, ci, np) }
                    ct.name_off[ci] = np
                    ct.name_len[ci] = n_end - np
                    ct.base_off[ci] = b_off
                    ct.base_len[ci] = b_len
                    ct.meta[0] = ci + 1
                    cur_comp = ci
                } else {
                    let li = dl.meta[0]
                    if li >= dl.max_lines { return di_set_err(sp, 8, li, d0) }
                    dl.comp_idx[li] = cur_comp
                    dl.p_start[li] = d0
                    dl.p_end[li] = line_end
                    dl.meta[0] = li + 1
                }
            }
            if nl >= end { break }
            p = nl + 1
            continue
        }
        if c == 34 {
            p = cg_skip_str_lit(src, p, end)
            continue
        }
        if c == 123 { depth += 1; p += 1; continue }
        if c == 125 {
            if depth > 0 { depth -= 1 }
            p += 1
            continue
        }
        if depth == 0 && cg_is_ident_ch(c) != 0 {
            let w_end = cg_scan_ident(src, p, end)
            let w_len = w_end - p
            if u8_eq(src, p, w_len, "struct") != 0 {
                let np = _di_parse_struct_decl(src, w_end, end, dt, t_out)
                if np < 0 { return di_set_err(sp, 8, -1, p) }
                p = np
                continue
            }
            if u8_eq(src, p, w_len, "fn") != 0 {
                let np = _di_parse_fn_decl(src, w_end, end, dt, t_out)
                if np < 0 { return di_set_err(sp, 8, -1, p) }
                p = np
                continue
            }
            p = w_end
            continue
        }
        p += 1
    }

    // Pass 1b: select target composition, resolve `extends` chain, replay directives
    let rerr = _di_replay_comp(src, ct, dl, target_comp, sp, t_out, g_out, sl)
    if rerr != 0 { return rerr }

    // Pass 2: autowire explicit binding dependencies from parsed structs & factories
    let werr2 = _di_wire_all_explicit(src, dt, sp, g_out, sl)
    if werr2 != 0 { return werr2 }

    // Pass 3: monotonic worklist auto-bind for untagged concrete structs referenced by roots or deps
    return _di_autobind_all(src, dt, sp, g_out, sl)
}

fn _di_replay_comp(src: u8_buf, ct: _DiCompTable, dl: _DiDirLines, target_comp: str, mut sp: DiSpec, mut t_out: i64_buf, mut g_out: i64_buf, mut sl: i64_buf) -> int {
    let nc = ct.meta[0]
    let nl_total = dl.meta[0]
    if nc == 0 {
        mut li = 0
        while li < nl_total {
            let err = _di_parse_directive_line(src, dl.p_start[li], dl.p_end[li], sp, t_out, g_out, sl)
            if err != 0 { return err }
            li += 1
        }
        return 0
    }

    mut target_ci = nc - 1
    let tlen = len(target_comp)
    if tlen > 0 {
        target_ci = -1
        mut ti = 0
        while ti < nc {
            if ct.name_len[ti] == tlen && u8_eq(src, ct.name_off[ti], tlen, target_comp) != 0 {
                target_ci = ti
                break
            }
            ti += 1
        }
        if target_ci < 0 { return di_set_err(sp, 3, -1, 0) }
    }

    mut chain = i64_buf(32)
    mut chain_len = 0
    mut walk = target_ci
    while walk >= 0 {
        mut ck = 0
        while ck < chain_len {
            if chain[ck] == walk { return di_set_err(sp, 6, -1, ct.name_off[walk]) }
            ck += 1
        }
        if chain_len >= 16 { return di_set_err(sp, 6, -1, ct.name_off[walk]) }
        chain[chain_len] = walk
        chain_len += 1
        if ct.base_len[walk] > 0 {
            let bci = _di_find_comp(ct, src, src, ct.base_off[walk], ct.base_len[walk])
            if bci < 0 { return di_set_err(sp, 15, -1, ct.base_off[walk]) }
            walk = bci
        } else {
            walk = -1
        }
    }

    di_set_composition_slice(sp, src, ct.name_off[target_ci], ct.name_len[target_ci])
    mut ci_pos = chain_len - 1
    while ci_pos >= 0 {
        let active_ci = chain[ci_pos]
        mut li = 0
        while li < nl_total {
            if dl.comp_idx[li] == active_ci {
                let err = _di_parse_directive_line(src, dl.p_start[li], dl.p_end[li], sp, t_out, g_out, sl)
                if err != 0 { return err }
            }
            li += 1
        }
        ci_pos -= 1
    }
    return 0
}

fn _di_wire_all_explicit(src: u8_buf, dt: _DiDeclTable, mut sp: DiSpec, mut tag_out: i64_buf, mut dsl: i64_buf) -> int {
    let nb = sp.meta[1]
    mut bi = 0
    while bi < nb {
        let f_len = sp.binds.factory_len[bi]
        if f_len > 0 {
            let f_off = sp.binds.factory_off[bi]
            let fi = _di_find_fn(dt, src, sp.pool, f_off, f_len)
            if fi < 0 { return di_set_err(sp, 11, bi, 0) }
            let ps = dt.fn_pstart[fi]
            let pc = dt.fn_pcount[fi]
            mut k = 0
            while k < pc {
                let pi = ps + k
                mut found_tag = _di_find_inject_tag(sp, f_off, f_len, src, dt.fp_name_off[pi], dt.fp_name_len[pi], tag_out)
                if found_tag == 0 {
                    found_tag = _di_find_inject_tag(sp, sp.binds.impl_off[bi], sp.binds.impl_len[bi], src, dt.fp_name_off[pi], dt.fp_name_len[pi], tag_out)
                }
                dsl[0] = dt.fp_name_off[pi]; dsl[1] = dt.fp_name_len[pi]
                dsl[2] = dt.fp_ty_off[pi]; dsl[3] = dt.fp_ty_len[pi]
                dsl[4] = tag_out[0]; dsl[5] = tag_out[1]
                let rc = di_bind_add_dep_slices(sp, bi, src, dsl)
                if rc < 0 { return 0 - rc }
                k += 1
            }
        } else {
            let i_off = sp.binds.impl_off[bi]
            let i_len = sp.binds.impl_len[bi]
            let si = _di_find_struct(dt, src, sp.pool, i_off, i_len)
            if si < 0 { return di_set_err(sp, 12, bi, 0) }
            let werr = _di_wire_struct_deps(sp, dt, src, bi, si, tag_out, dsl)
            if werr != 0 { return werr }
        }
        bi += 1
    }
    return 0
}

fn _di_autobind_all(src: u8_buf, dt: _DiDeclTable, mut sp: DiSpec, mut tag_out: i64_buf, mut bsl: i64_buf) -> int {
    let nr = sp.meta[3]
    mut ri = 0
    while ri < nr {
        let ar = _di_try_autobind(sp, dt, src, sp.roots.contract_off[ri], sp.roots.contract_len[ri], sp.roots.tag_len[ri], bsl, tag_out)
        if ar < 0 { return 0 - ar }
        ri += 1
    }
    // Monotonic worklist: new auto-bound structs append to sp.meta[1], so a single pass visits all.
    mut bj = 0
    while bj < sp.meta[1] {
        mut di = sp.binds.dfirst[bj]
        while di >= 0 {
            let ar = _di_try_autobind(sp, dt, src, sp.deps.contract_off[di], sp.deps.contract_len[di], sp.deps.tag_len[di], bsl, tag_out)
            if ar < 0 { return 0 - ar }
            di = sp.deps.next[di]
        }
        bj += 1
    }
    return 0
}

// Parses `src[start..end]` selecting the last declared composition (backwards-compatible wrapper).
pub fn di_parse(src: u8_buf, start: int, end: int, mut sp: DiSpec) -> int {
    return di_parse_named(src, start, end, "", sp)
}
