// Pure Rush replacement for tools/std_api.py.
// Generates or checks docs/stdlib.json from std/*.r and src/kernels/math_functions.inc.
//
// Usage:
//   build/rush --io tools/std_api.r
//   build/rush --io tools/std_api.r -- --check

struct Buf {
    data: u8_buf,
    len: int,
    cap: int
}

fn buf_new(cap0: int) -> Buf {
    mut cap = cap0
    if cap < 64 { cap = 64 }
    return Buf { data: u8_buf(cap), len: 0, cap: cap }
}

fn buf_grow(mut b: Buf, need: int) {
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

fn buf_byte(mut b: Buf, ch: int) {
    buf_grow(b, 1)
    b.data[b.len] = ch
    b.len = b.len + 1
    return 0
}

fn buf_str(mut b: Buf, s: str) {
    let n = len(s)
    if n <= 0 { return 0 }
    buf_grow(b, n)
    u8_write_str(b.data, b.len, s)
    b.len = b.len + n
    return 0
}

fn buf_slice(mut b: Buf, src: u8_buf, off: int, n: int) {
    if n <= 0 { return 0 }
    buf_grow(b, n)
    buf_copy(b.data, b.len, src, off, n)
    b.len = b.len + n
    return 0
}

fn buf_to_str(b: Buf) -> str {
    if b.len <= 0 { return "" }
    return io_string(b.data, 0, b.len)
}

fn slice_to_str(src: u8_buf, off: int, n: int) -> str {
    if n <= 0 { return "" }
    return io_string(src, off, n)
}

fn slice_eq_str(src: u8_buf, off: int, n: int, s: str) -> int {
    if n != len(s) { return 0 }
    if n == 0 { return 1 }
    return u8_eq(src, off, n, s)
}

fn slice_starts_str(src: u8_buf, off: int, end: int, s: str) -> int {
    let m = len(s)
    if end - off < m { return 0 }
    return u8_eq(src, off, m, s)
}

fn slice_eq_slice(a: u8_buf, aoff: int, alen: int, b: u8_buf, boff: int, blen: int) -> int {
    if alen != blen { return 0 }
    for i in irange(0, alen) {
        if a[aoff + i] != b[boff + i] { return 0 }
    }
    return 1
}

fn slice_cmp_slice(a: u8_buf, aoff: int, alen: int, b: u8_buf, boff: int, blen: int) -> int {
    mut lim = alen
    if blen < lim { lim = blen }
    for i in irange(0, lim) {
        let ca = a[aoff + i]
        let cb = b[boff + i]
        if ca < cb { return -1 }
        if ca > cb { return 1 }
    }
    if alen < blen { return -1 }
    if alen > blen { return 1 }
    return 0
}

fn is_ws(ch: int) -> int {
    if ch == 32 || ch == 9 || ch == 10 || ch == 13 || ch == 11 || ch == 12 { return 1 }
    return 0
}

fn is_word(ch: int) -> int {
    if (ch >= 48 && ch <= 57) || (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || ch == 95 { return 1 }
    return 0
}

fn is_digit(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return 1 }
    return 0
}

fn buf_hex_byte(mut b: Buf, val: int) {
    let hi = (val >> 4) & 15
    let lo = val & 15
    if hi < 10 { buf_byte(b, 48 + hi) } else { buf_byte(b, 87 + hi) }
    if lo < 10 { buf_byte(b, 48 + lo) } else { buf_byte(b, 87 + lo) }
    return 0
}

fn buf_json_esc_slice(mut b: Buf, src: u8_buf, off: int, n: int) {
    buf_byte(b, 34)
    mut run_start = 0
    mut i = 0
    while i < n {
        let c = src[off + i] & 255
        if c == 34 || c == 92 || c < 32 {
            if i > run_start {
                buf_slice(b, src, off + run_start, i - run_start)
            }
            if c == 34 {
                buf_byte(b, 92); buf_byte(b, 34)
            } else if c == 92 {
                buf_byte(b, 92); buf_byte(b, 92)
            } else if c == 8 {
                buf_byte(b, 92); buf_byte(b, 98)
            } else if c == 12 {
                buf_byte(b, 92); buf_byte(b, 102)
            } else if c == 10 {
                buf_byte(b, 92); buf_byte(b, 110)
            } else if c == 13 {
                buf_byte(b, 92); buf_byte(b, 114)
            } else if c == 9 {
                buf_byte(b, 92); buf_byte(b, 116)
            } else {
                buf_byte(b, 92); buf_byte(b, 117)
                buf_byte(b, 48); buf_byte(b, 48)
                buf_hex_byte(b, c)
            }
            run_start = i + 1
        }
        i = i + 1
    }
    if n > run_start {
        buf_slice(b, src, off + run_start, n - run_start)
    }
    buf_byte(b, 34)
    return 0
}

fn buf_json_str(mut b: Buf, s: str) {
    let n = len(s)
    if n <= 0 {
        buf_byte(b, 34)
        buf_byte(b, 34)
        return 0
    }
    mut tmp = u8_buf(n)
    u8_write_str(tmp, 0, s)
    buf_json_esc_slice(b, tmp, 0, n)
    return 0
}

fn read_file_into(mut b: Buf, path: str) {
    let sz = io_stat(path, 0)
    assert(sz >= 0, "Failed to stat input file")
    let fd = io_open(path, 0)
    assert(fd >= 0, "Failed to open input file")
    buf_grow(b, sz + 1)
    mut done = 0
    while done < sz {
        let got = io_read(fd, b.data, b.len + done, sz - done)
        assert(got > 0, "Short read from input file")
        done = done + got
    }
    io_close(fd)
    b.len = b.len + done
    return 0
}

fn read_file_all(path: str) -> Buf {
    let sz = io_stat(path, 0)
    assert(sz >= 0, "Failed to stat input file")
    mut b = buf_new(sz + 1)
    read_file_into(b, path)
    return b
}

fn write_file_all(path: str, b: Buf) {
    let fd = io_open(path, 5)
    assert(fd >= 0, "Failed to open output file")
    let tr = io_truncate(fd, 0)
    assert(tr == 0, "Failed to truncate output file")
    mut done = 0
    while done < b.len {
        let put = io_write(fd, b.data, done, b.len - done)
        assert(put > 0, "Short write to output file")
        done = done + put
    }
    let cr = io_close(fd)
    assert(cr == 0, "Failed to close output file")
    return 0
}

fn resolve_root() -> str {
    let src = io_source()
    if len(src) > 0 {
        let real = io_realpath(src)
        let n = len(real)
        let suffix = "/tools/std_api.r"
        let sn = len(suffix)
        if n > sn {
            mut tb = u8_buf(n + 1)
            u8_write_str(tb, 0, real)
            if u8_eq(tb, n - sn, sn, suffix) != 0 {
                return io_string(tb, 0, n - sn)
            }
        }
    }
    let cwd = io_realpath(".")
    assert(len(cwd) > 0, "Failed to resolve repository root")
    return cwd
}

fn join_path(root: str, rel: str) -> str {
    mut b = buf_new(len(root) + len(rel) + 2)
    buf_str(b, root)
    buf_byte(b, 47)
    buf_str(b, rel)
    return buf_to_str(b)
}

fn read_version(root: str) -> str {
    let raw = read_file_all(join_path(root, "VERSION"))
    mut s = 0
    mut e = raw.len
    while s < e && is_ws(raw.data[s]) != 0 { s = s + 1 }
    while e > s && is_ws(raw.data[e - 1]) != 0 { e = e - 1 }
    return slice_to_str(raw.data, s, e - s)
}

fn add_pool_slice(mut pool: Buf, src: u8_buf, off: int, n: int) -> int {
    let p = pool.len
    buf_slice(pool, src, off, n)
    return p
}

fn add_pool_str(mut pool: Buf, s: str) -> int {
    let p = pool.len
    buf_str(pool, s)
    return p
}

// Store normalized struct body into pool (equivalent to Python's
// re.sub(r"\s*,\s*", ",", " ".join(fields.split())) with optional "readonly ").
fn add_normalized_struct_body(mut pool: Buf, src: u8_buf, body_off: int, body_len: int, is_ro: int) -> int {
    let start_pos = pool.len
    if is_ro != 0 { buf_str(pool, "readonly ") }
    mut tmp = buf_new(body_len + 8)
    mut i = body_off
    let end = body_off + body_len
    mut in_space = 1
    while i < end {
        let ch = src[i]
        if is_ws(ch) != 0 {
            if in_space == 0 {
                buf_byte(tmp, 32)
                in_space = 1
            }
        } else {
            buf_byte(tmp, ch)
            in_space = 0
        }
        i = i + 1
    }
    while tmp.len > 0 && tmp.data[tmp.len - 1] == 32 {
        tmp.len = tmp.len - 1
    }
    mut j = 0
    while j < tmp.len {
        let ch = tmp.data[j]
        if ch == 44 {
            while pool.len > start_pos && pool.data[pool.len - 1] == 32 {
                pool.len = pool.len - 1
            }
            buf_byte(pool, 44)
            j = j + 1
            while j < tmp.len && tmp.data[j] == 32 {
                j = j + 1
            }
        } else {
            buf_byte(pool, ch)
            j = j + 1
        }
    }
    return start_pos
}

fn expand_derive_builder(
    decl: Buf,
    pos: int,
    le: int,
    mut pool: Buf,
    st_tab: i64_buf,
    st_count: int,
    mut fn_tab: i64_buf,
    fn_count0: int
) -> int {
    let max_sigs = len(fn_tab) / 6
    mut kind = -1
    mut ap = pos + 14
    if slice_starts_str(decl.data, ap, le, "!(") != 0 {
        kind = 0
        ap = ap + 2
    } else {
        if slice_starts_str(decl.data, ap, le, "_as!(") != 0 {
            kind = 1
            ap = ap + 5
        } else {
            if slice_starts_str(decl.data, ap, le, "_default!(") != 0 {
                kind = 2
                ap = ap + 10
            } else {
                if slice_starts_str(decl.data, ap, le, "_with!(") != 0 {
                    kind = 3
                    ap = ap + 7
                }
            }
        }
    }
    if kind < 0 { return fn_count0 }

    mut ae = ap
    while ae < le && decl.data[ae] != 41 { ae = ae + 1 }
    assert(ae < le, "Missing closing paren in derive_builder!")

    mut arg_off = i64_buf(4)
    mut arg_len = i64_buf(4)
    mut nargs = 0
    mut cur = ap
    while cur <= ae && nargs < 4 {
        mut ce = cur
        while ce < ae && decl.data[ce] != 44 { ce = ce + 1 }
        mut ts = cur
        mut te = ce
        while ts < te && is_ws(decl.data[ts]) != 0 { ts = ts + 1 }
        while te > ts && is_ws(decl.data[te - 1]) != 0 { te = te - 1 }
        if te > ts {
            arg_off[nargs] = ts
            arg_len[nargs] = te - ts
            nargs = nargs + 1
        }
        cur = ce + 1
    }
    if nargs == 0 { return fn_count0 }

    let tn_off = arg_off[0]
    let tn_len = arg_len[0]
    mut found_st = -1
    for si in irange(0, st_count) {
        let sidx = si * 6
        if slice_eq_slice(pool.data, st_tab[sidx + 0], st_tab[sidx + 1], decl.data, tn_off, tn_len) != 0 {
            found_st = si
        }
    }
    assert(found_st >= 0, "derive_builder target struct not found")

    mut pfx_off = tn_off
    mut pfx_len = tn_len
    mut ret_off = tn_off
    mut ret_len = tn_len
    mut has_seed = 1
    mut ctor_sfx = "_builder"
    if kind == 1 {
        assert(nargs >= 2, "derive_builder_as! requires 2 args")
        pfx_off = arg_off[1]; pfx_len = arg_len[1]
    }
    if kind == 2 {
        assert(nargs >= 2, "derive_builder_default! requires 2 args")
        pfx_off = arg_off[1]; pfx_len = arg_len[1]
        has_seed = 0
    }
    if kind == 3 {
        assert(nargs >= 3, "derive_builder_with! requires 3 args")
        pfx_off = arg_off[1]; pfx_len = arg_len[1]
        ret_off = arg_off[2]; ret_len = arg_len[2]
        ctor_sfx = "_from"
    }

    mut fn_count = fn_count0
    // 1. Constructor
    assert(fn_count < max_sigs, "Too many functions")
    let cidx = fn_count * 6
    mut co = pool.len
    buf_slice(pool, decl.data, pfx_off, pfx_len)
    buf_str(pool, ctor_sfx)
    fn_tab[cidx + 0] = co
    fn_tab[cidx + 1] = pool.len - co
    co = pool.len
    if has_seed != 0 {
        buf_str(pool, "seed: ")
        buf_slice(pool, decl.data, tn_off, tn_len)
    }
    fn_tab[cidx + 2] = co
    fn_tab[cidx + 3] = pool.len - co
    fn_tab[cidx + 4] = add_pool_slice(pool, decl.data, tn_off, tn_len)
    fn_tab[cidx + 5] = tn_len
    fn_count = fn_count + 1

    // 2. Copy raw struct body out of pool so buf_grow on pool cannot invalidate it.
    let sbase = found_st * 6
    let fraw_off = st_tab[sbase + 4]
    let fraw_len = st_tab[sbase + 5]
    mut fraw = buf_new(fraw_len + 1)
    buf_slice(fraw, pool.data, fraw_off, fraw_len)

    mut fc = 0
    while fc < fraw.len {
        mut fe = fc
        while fe < fraw.len && fraw.data[fe] != 44 { fe = fe + 1 }
        mut item_s = fc
        mut item_e = fe
        while item_s < item_e && is_ws(fraw.data[item_s]) != 0 { item_s = item_s + 1 }
        while item_e > item_s && is_ws(fraw.data[item_e - 1]) != 0 { item_e = item_e - 1 }
        if item_e > item_s {
            mut colon = item_s
            while colon < item_e && fraw.data[colon] != 58 { colon = colon + 1 }
            if colon < item_e {
                mut le_lhs = colon
                while le_lhs > item_s && is_ws(fraw.data[le_lhs - 1]) != 0 { le_lhs = le_lhs - 1 }
                mut ls_lhs = le_lhs
                while ls_lhs > item_s && is_ws(fraw.data[ls_lhs - 1]) == 0 { ls_lhs = ls_lhs - 1 }
                mut rs_rhs = colon + 1
                mut re_rhs = item_e
                while rs_rhs < re_rhs && is_ws(fraw.data[rs_rhs]) != 0 { rs_rhs = rs_rhs + 1 }
                while re_rhs > rs_rhs && is_ws(fraw.data[re_rhs - 1]) != 0 { re_rhs = re_rhs - 1 }
                if le_lhs > ls_lhs {
                    assert(fn_count < max_sigs, "Too many functions")
                    let widx = fn_count * 6
                    mut wo = pool.len
                    buf_slice(pool, decl.data, pfx_off, pfx_len)
                    buf_str(pool, "_with_")
                    buf_slice(pool, fraw.data, ls_lhs, le_lhs - ls_lhs)
                    fn_tab[widx + 0] = wo
                    fn_tab[widx + 1] = pool.len - wo
                    wo = pool.len
                    buf_str(pool, "mut b: ")
                    buf_slice(pool, decl.data, tn_off, tn_len)
                    buf_str(pool, ", v: ")
                    buf_slice(pool, fraw.data, rs_rhs, re_rhs - rs_rhs)
                    fn_tab[widx + 2] = wo
                    fn_tab[widx + 3] = pool.len - wo
                    fn_tab[widx + 4] = add_pool_slice(pool, decl.data, tn_off, tn_len)
                    fn_tab[widx + 5] = tn_len
                    fn_count = fn_count + 1
                }
            }
        }
        fc = fe + 1
    }

    // 3. Build function
    assert(fn_count < max_sigs, "Too many functions")
    let bidx = fn_count * 6
    mut bo = pool.len
    buf_slice(pool, decl.data, pfx_off, pfx_len)
    buf_str(pool, "_build")
    fn_tab[bidx + 0] = bo
    fn_tab[bidx + 1] = pool.len - bo
    bo = pool.len
    buf_str(pool, "mut b: ")
    buf_slice(pool, decl.data, tn_off, tn_len)
    fn_tab[bidx + 2] = bo
    fn_tab[bidx + 3] = pool.len - bo
    fn_tab[bidx + 4] = add_pool_slice(pool, decl.data, ret_off, ret_len)
    fn_tab[bidx + 5] = ret_len
    return fn_count + 1
}

fn add_native_math(root: str, mut pool: Buf, mut fn_tab: i64_buf, fn_count0: int) -> int {
    let max_sigs = len(fn_tab) / 6
    mut fn_count = fn_count0
    let native = read_file_all(join_path(root, "src/kernels/math_functions.inc"))
    mut np = 0
    while np < native.len {
        mut nl = np
        while nl < native.len && native.data[nl] != 10 { nl = nl + 1 }
        mut mp = np
        while mp < nl && is_ws(native.data[mp]) != 0 { mp = mp + 1 }
        if slice_starts_str(native.data, mp, nl, "RUSH_MATH ") != 0 {
            let n0 = mp + 10
            mut n1 = n0
            while n1 < nl && is_word(native.data[n1]) != 0 { n1 = n1 + 1 }
            if n1 > n0 && slice_starts_str(native.data, n1, nl, ", ") != 0 {
                let ar_ch = native.data[n1 + 2]
                if ar_ch == 49 || ar_ch == 50 {
                    assert(fn_count < max_sigs, "Too many functions")
                    let midx = fn_count * 6
                    fn_tab[midx + 0] = add_pool_slice(pool, native.data, n0, n1 - n0)
                    fn_tab[midx + 1] = n1 - n0
                    mut args_s = "x:float"
                    if ar_ch == 50 { args_s = "x:float,y:float" }
                    fn_tab[midx + 2] = add_pool_str(pool, args_s)
                    fn_tab[midx + 3] = len(args_s)
                    fn_tab[midx + 4] = add_pool_str(pool, "float")
                    fn_tab[midx + 5] = 5
                    fn_count = fn_count + 1
                }
            }
        }
        np = nl + 1
    }
    return fn_count
}

fn sort_fn_indices(pool: Buf, fn_tab: i64_buf, fn_count: int) -> i64_buf {
    mut order = i64_buf(fn_count + 1)
    for i in irange(0, fn_count) { order[i] = i }
    for i in irange(1, fn_count) {
        let key_idx = order[i]
        let kbase = key_idx * 6
        mut j = i - 1
        while j >= 0 {
            let cur_idx = order[j]
            let cbase = cur_idx * 6
            if slice_cmp_slice(pool.data, fn_tab[cbase + 0], fn_tab[cbase + 1], pool.data, fn_tab[kbase + 0], fn_tab[kbase + 1]) > 0 {
                order[j + 1] = cur_idx
                j = j - 1
            } else {
                break
            }
        }
        order[j + 1] = key_idx
    }
    return order
}

fn emit_module_structs(mut out: Buf, pool: Buf, st_tab: i64_buf, st_count: int) {
    buf_str(out, "      ")
    buf_json_str(out, "structs")
    if st_count == 0 {
        buf_str(out, ": {},")
        buf_byte(out, 10)
        return 0
    }
    buf_str(out, ": {")
    buf_byte(out, 10)
    for i in irange(0, st_count) {
        let sbase = i * 6
        buf_str(out, "        ")
        buf_json_esc_slice(out, pool.data, st_tab[sbase + 0], st_tab[sbase + 1])
        buf_str(out, ": ")
        buf_json_esc_slice(out, pool.data, st_tab[sbase + 2], st_tab[sbase + 3])
        if i + 1 < st_count { buf_byte(out, 44) }
        buf_byte(out, 10)
    }
    buf_str(out, "      },")
    buf_byte(out, 10)
    return 0
}

fn emit_module_fns(mut out: Buf, pool: Buf, fn_tab: i64_buf, fn_count: int) -> int {
    let order = sort_fn_indices(pool, fn_tab, fn_count)
    mut has_save_png = 0
    mut vis_count = 0
    mut vis = i64_buf(fn_count + 1)
    for i in irange(0, fn_count) {
        let fidx = order[i]
        let fbase = fidx * 6
        if slice_eq_str(pool.data, fn_tab[fbase + 0], fn_tab[fbase + 1], "save_png") != 0 {
            has_save_png = 1
        }
        if fn_tab[fbase + 1] > 0 && pool.data[fn_tab[fbase + 0]] != 95 {
            if vis_count > 0 {
                let pbase = vis[vis_count - 1] * 6
                if slice_eq_slice(pool.data, fn_tab[pbase + 0], fn_tab[pbase + 1], pool.data, fn_tab[fbase + 0], fn_tab[fbase + 1]) != 0 {
                    vis[vis_count - 1] = fidx
                } else {
                    vis[vis_count] = fidx
                    vis_count = vis_count + 1
                }
            } else {
                vis[vis_count] = fidx
                vis_count = vis_count + 1
            }
        }
    }

    buf_str(out, "      ")
    buf_json_str(out, "functions")
    buf_str(out, ": {")
    buf_byte(out, 10)
    for i in irange(0, vis_count) {
        let fbase = vis[i] * 6
        buf_str(out, "        ")
        buf_json_esc_slice(out, pool.data, fn_tab[fbase + 0], fn_tab[fbase + 1])
        buf_str(out, ": ")
        buf_byte(out, 34)
        buf_byte(out, 40)
        buf_slice(out, pool.data, fn_tab[fbase + 2], fn_tab[fbase + 3])
        buf_str(out, ") -> ")
        buf_slice(out, pool.data, fn_tab[fbase + 4], fn_tab[fbase + 5])
        buf_byte(out, 34)
        if i + 1 < vis_count { buf_byte(out, 44) }
        buf_byte(out, 10)
    }
    buf_str(out, "      },")
    buf_byte(out, 10)
    return has_save_png
}

fn emit_module_json(mut out: Buf, root: str, mod_name: str, imp_name: str, example: str, s0: str, s1: str, s2: str) {
    mut decl = buf_new(65536)
    read_file_into(decl, join_path(root, s0))
    if len(s1) > 0 {
        buf_byte(decl, 10)
        read_file_into(decl, join_path(root, s1))
    }
    if len(s2) > 0 {
        buf_byte(decl, 10)
        read_file_into(decl, join_path(root, s2))
    }

    mut pool = buf_new(65536)
    let max_structs = 64
    mut st_tab = i64_buf(max_structs * 6)
    mut st_count = 0
    mut st_line_count = 0

    let max_sigs = 256
    mut fn_tab = i64_buf(max_sigs * 6)
    mut fn_count = 0
    mut fn_line_count = 0

    mut pos = 0
    let total = decl.len
    while pos < total {
        mut le = pos
        while le < total && decl.data[le] != 10 { le = le + 1 }

        mut p = pos
        mut is_pub = 0
        if slice_starts_str(decl.data, p, le, "pub ") != 0 {
            is_pub = 1
            p = p + 4
        }

        if slice_starts_str(decl.data, p, le, "fn ") != 0 {
            fn_line_count = fn_line_count + 1
            let nstart = p + 3
            mut q = nstart
            while q < le && is_word(decl.data[q]) != 0 { q = q + 1 }
            let nlen = q - nstart
            assert(nlen > 0 && q < le && decl.data[q] == 40, "Malformed fn declaration")
            let astart = q + 1
            mut r = astart
            while r < le && decl.data[r] != 41 { r = r + 1 }
            assert(r < le, "Missing closing paren in fn declaration")
            let alen = r - astart
            r = r + 1
            assert(slice_starts_str(decl.data, r, le, " -> ") != 0, "Missing return arrow in fn declaration")
            r = r + 4
            let ret_start = r
            if slice_starts_str(decl.data, r, le, "readonly ") != 0 { r = r + 9 }
            let rt_word = r
            while r < le && is_word(decl.data[r]) != 0 { r = r + 1 }
            assert(r > rt_word, "Missing return type in fn declaration")
            if slice_starts_str(decl.data, r, le, "[]") != 0 { r = r + 2 }
            let ret_len = r - ret_start
            assert(slice_starts_str(decl.data, r, le, " {") != 0, "Missing opening brace in fn declaration")
            assert(fn_count < max_sigs, "Too many functions")
            let idx = fn_count * 6
            fn_tab[idx + 0] = add_pool_slice(pool, decl.data, nstart, nlen)
            fn_tab[idx + 1] = nlen
            fn_tab[idx + 2] = add_pool_slice(pool, decl.data, astart, alen)
            fn_tab[idx + 3] = alen
            fn_tab[idx + 4] = add_pool_slice(pool, decl.data, ret_start, ret_len)
            fn_tab[idx + 5] = ret_len
            fn_count = fn_count + 1
        } else {
            mut is_ro = 0
            mut sp = p
            if slice_starts_str(decl.data, sp, le, "readonly ") != 0 {
                is_ro = 1
                sp = sp + 9
            }
            if slice_starts_str(decl.data, sp, le, "struct ") != 0 {
                st_line_count = st_line_count + 1
                let nstart = sp + 7
                mut q = nstart
                while q < le && is_word(decl.data[q]) != 0 { q = q + 1 }
                let nlen = q - nstart
                assert(nlen > 0 && slice_starts_str(decl.data, q, le, " {") != 0, "Malformed struct declaration")
                let bstart = q + 2
                mut r = bstart
                while r < total && decl.data[r] != 125 { r = r + 1 }
                assert(r < total && r > bstart, "Malformed struct body")
                let blen = r - bstart
                assert(st_count < max_structs, "Too many structs")
                let sidx = st_count * 6
                st_tab[sidx + 0] = add_pool_slice(pool, decl.data, nstart, nlen)
                st_tab[sidx + 1] = nlen
                let norm_off = add_normalized_struct_body(pool, decl.data, bstart, blen, is_ro)
                st_tab[sidx + 2] = norm_off
                st_tab[sidx + 3] = pool.len - norm_off
                st_tab[sidx + 4] = add_pool_slice(pool, decl.data, bstart, blen)
                st_tab[sidx + 5] = blen
                st_count = st_count + 1
            } else {
                if is_pub == 0 && slice_starts_str(decl.data, pos, le, "derive_builder") != 0 {
                    fn_count = expand_derive_builder(decl, pos, le, pool, st_tab, st_count, fn_tab, fn_count)
                }
            }
        }
        pos = le + 1
    }

    assert(fn_count >= fn_line_count, "Unparsed fn declaration")
    assert(st_count == st_line_count, "Unparsed struct declaration")

    if len(mod_name) == 4 && len(imp_name) == 0 {
        fn_count = add_native_math(root, pool, fn_tab, fn_count)
    }

    buf_str(out, "    ")
    buf_json_str(out, mod_name)
    buf_str(out, ": {")
    buf_byte(out, 10)

    if len(imp_name) == 0 {
        buf_str(out, "      ")
        buf_json_str(out, "imports")
        buf_str(out, ": [],")
        buf_byte(out, 10)
    } else {
        buf_str(out, "      ")
        buf_json_str(out, "imports")
        buf_str(out, ": [")
        buf_byte(out, 10)
        buf_str(out, "        ")
        buf_json_str(out, imp_name)
        buf_byte(out, 10)
        buf_str(out, "      ],")
        buf_byte(out, 10)
    }

    buf_str(out, "      ")
    buf_json_str(out, "sources")
    buf_str(out, ": [")
    buf_byte(out, 10)
    buf_str(out, "        ")
    buf_json_str(out, s0)
    if len(s1) > 0 { buf_byte(out, 44) }
    buf_byte(out, 10)
    if len(s1) > 0 {
        buf_str(out, "        ")
        buf_json_str(out, s1)
        if len(s2) > 0 { buf_byte(out, 44) }
        buf_byte(out, 10)
    }
    if len(s2) > 0 {
        buf_str(out, "        ")
        buf_json_str(out, s2)
        buf_byte(out, 10)
    }
    buf_str(out, "      ],")
    buf_byte(out, 10)

    buf_str(out, "      ")
    buf_json_str(out, "example")
    buf_str(out, ": ")
    buf_json_str(out, example)
    buf_byte(out, 44)
    buf_byte(out, 10)

    emit_module_structs(out, pool, st_tab, st_count)
    let has_save_png = emit_module_fns(out, pool, fn_tab, fn_count)

    buf_str(out, "      ")
    buf_json_str(out, "requires_io")
    if has_save_png != 0 {
        buf_str(out, ": [")
        buf_byte(out, 10)
        buf_str(out, "        ")
        buf_json_str(out, "save_png")
        buf_byte(out, 10)
        buf_str(out, "      ]")
    } else {
        buf_str(out, ": []")
    }
    buf_byte(out, 10)
    buf_str(out, "    }")
    return 0
}

fn emit_kv(mut out: Buf, k: str, v: str) {
    buf_str(out, "  ")
    buf_json_str(out, k)
    buf_str(out, ": ")
    buf_json_str(out, v)
    buf_byte(out, 44)
    buf_byte(out, 10)
    return 0
}

fn generate(root: str) -> Buf {
    let version = read_version(root)
    mut out = buf_new(32768)
    buf_byte(out, 123)
    buf_byte(out, 10)
    buf_str(out, "  ")
    buf_json_str(out, "schema")
    buf_str(out, ": 1,")
    buf_byte(out, 10)
    emit_kv(out, "version", version)
    emit_kv(out, "vector_operators", "Vec2/3/4 of equal dimension support +, -, unary -, scalar * v, v * scalar, v / scalar. Compound assignment to locals rebinds the result.")
    emit_kv(out, "platform", "Darwin arm64")
    emit_kv(out, "import", "use NAME at file start, separated by newlines or semicolons")
    emit_kv(out, "numbers", "int is signed i64, float is binary64, integer arguments widen to float")
    emit_kv(out, "buffers", "zero-based, f64_buf(n), i64_buf(n), u8_buf(n), len(data)")
    emit_kv(out, "ownership", "structs and buffers alias on assignment. matrix() borrows its data.")
    emit_kv(out, "check", "build/rush --check file.r")
    buf_str(out, "  ")
    buf_json_str(out, "modules")
    buf_str(out, ": {")
    buf_byte(out, 10)
    emit_module_json(out, root, "math", "", "examples/math.r", "std/math.r", "std/tensor.r", "std/pipe.r")
    buf_byte(out, 10)
    buf_str(out, "  }")
    buf_byte(out, 10)
    buf_byte(out, 125)
    buf_byte(out, 10)
    return out
}

let root = resolve_root()
let target = join_path(root, "docs/stdlib.json")
let generated = generate(root)

mut check = 0
if io_argc() >= 1 && str_eq(io_arg(0), "--check") != 0 {
    check = 1
}

if check != 0 {
    let existing = read_file_all(target)
    mut same = 0
    if existing.len == generated.len {
        same = slice_eq_slice(existing.data, 0, existing.len, generated.data, 0, generated.len)
    }
    assert(same != 0, "Stale stdlib.json. Run build/rush --io tools/std_api.r")
} else {
    write_file_all(target, generated)
}
0
