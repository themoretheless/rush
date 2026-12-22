// Declarative pure-Rush test harness replacing Python compiler test runners.
// Usage:
//   build/rush --io tests/rush/harness.r -- <build_dir> <suite.cases>

struct Buf {
    data: u8_buf,
    len: int,
    cap: int
}

struct StrList {
    pool: Buf,
    offs: i64_buf,
    lens: i64_buf,
    count: int,
    cap: int
}

struct Ctx {
    root: str,
    build: str,
    rush: str,
    aot_obj: str,
    lib_a: str,
    x64_driver: str,
    x64_print: str,
    tmp: str,
    script_p: str,
    asm1_p: str,
    asm2_p: str,
    exe_p: str,
    out_p: str,
    err_p: str,
    prefixes: StrList,
    prefix_vals: StrList,
    passed: int
}

struct CaseSpec {
    name: str,
    mode: str,
    expect: str,
    has_expect: int,
    expect_empty: int,
    expected_rc: int,
    flags: StrList,
    args: StrList,
    prefix: str,
    file_rel: str,
    do_check: int,
    det: int,
    no_space: int,
    no_file: str,
    unlink_f: str,
    raw: int,
    is_eval: int,
    suffix_zero: int,
    empty_stdout: int,
    stdout_has: StrList,
    stderr_has: StrList,
    code: str,
    line_no: int,
    msg: str,
    check_arch: int,
    keep_nl: int,
    body: Buf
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

fn buf_cstr(mut b: Buf, s: str) {
    buf_str(b, s)
    buf_byte(b, 0)
    return 0
}

fn buf_slice(mut b: Buf, src: u8_buf, off: int, n: int) {
    if n <= 0 { return 0 }
    buf_grow(b, n)
    buf_copy(b.data, b.len, src, off, n)
    b.len = b.len + n
    return 0
}

fn buf_int(mut b: Buf, val0: int) {
    if val0 == 0 {
        buf_byte(b, 48)
        return 0
    }
    mut v = val0
    if v < 0 { buf_byte(b, 45) }
    // Count down from a negative value: the smallest one has no opposite
    if v > 0 { v = 0 - v }
    mut tmp = u8_buf(32)
    mut k = 0
    while v < 0 {
        tmp[k] = 48 - (v % 10)
        v = v / 10
        k = k + 1
    }
    while k > 0 {
        k = k - 1
        buf_byte(b, tmp[k])
    }
    return 0
}

fn buf_to_str(b: Buf) -> str {
    if b.len <= 0 { return "" }
    return io_string(b.data, 0, b.len)
}

fn buf_eq(a: Buf, b: Buf) -> int {
    if a.len != b.len { return 0 }
    if a.len == 0 { return 1 }
    return io_compare(a.data, 0, b.data, 0, a.len) == 0
}

fn str_eq(a: str, b: str) -> int {
    let n = len(a)
    if n != len(b) { return 0 }
    if n == 0 { return 1 }
    mut ba = u8_buf(n)
    u8_write_str(ba, 0, a)
    return u8_eq(ba, 0, n, b)
}

fn str_cat2(a: str, b: str) -> str {
    mut out = buf_new(len(a) + len(b) + 1)
    buf_str(out, a)
    buf_str(out, b)
    return buf_to_str(out)
}

fn str_cat3(a: str, b: str, c: str) -> str {
    mut out = buf_new(len(a) + len(b) + len(c) + 1)
    buf_str(out, a)
    buf_str(out, b)
    buf_str(out, c)
    return buf_to_str(out)
}

fn str_starts(s: str, pre: str) -> int {
    let np = len(pre)
    if len(s) < np { return 0 }
    if np == 0 { return 1 }
    mut b = u8_buf(len(s))
    u8_write_str(b, 0, s)
    return u8_eq(b, 0, np, pre)
}

fn str_find(hay: str, needle: str) -> int {
    let nh = len(hay)
    let nn = len(needle)
    if nn == 0 { return 0 }
    if nh < nn { return -1 }
    mut b = u8_buf(nh)
    u8_write_str(b, 0, hay)
    return u8_find(b, 0, nh, needle)
}

fn str_find_from(hay: str, start: int, needle: str) -> int {
    let nh = len(hay)
    let nn = len(needle)
    if nn == 0 { return start }
    if start < 0 || start + nn > nh { return -1 }
    mut b = u8_buf(nh)
    u8_write_str(b, 0, hay)
    return u8_find(b, start, nh, needle)
}

fn str_contains(hay: str, needle: str) -> int {
    return str_find(hay, needle) >= 0
}

fn str_trim_buf(b: Buf) -> str {
    mut lo = 0
    while lo < b.len {
        let ch = b.data[lo]
        if ch == 32 || ch == 9 || ch == 10 || ch == 13 { lo = lo + 1 } else { break }
    }
    mut hi = b.len
    while hi > lo {
        let ch = b.data[hi - 1]
        if ch == 32 || ch == 9 || ch == 10 || ch == 13 { hi = hi - 1 } else { break }
    }
    if hi <= lo { return "" }
    return io_string(b.data, lo, hi - lo)
}

fn str_trim(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = buf_new(n)
    buf_str(b, s)
    return str_trim_buf(b)
}

fn str_replace_all(src: str, pat: str, rep: str) -> str {
    let np = len(pat)
    if np == 0 || len(src) < np { return src }
    mut sb = u8_buf(len(src))
    u8_write_str(sb, 0, src)
    mut out = buf_new(len(src) + 64)
    mut pos = 0
    while pos < len(src) {
        let idx = u8_find(sb, pos, len(src), pat)
        if idx < 0 {
            buf_slice(out, sb, pos, len(src) - pos)
            break
        }
        buf_slice(out, sb, pos, idx - pos)
        buf_str(out, rep)
        pos = idx + np
    }
    return buf_to_str(out)
}

fn parse_int(s: str) -> int {
    let t = str_trim(s)
    if len(t) == 0 { return 0 }
    mut b = u8_buf(len(t))
    u8_write_str(b, 0, t)
    mut i = 0
    mut neg = 0
    if b[0] == 45 { neg = 1; i = 1 }
    mut v = 0
    while i < len(t) {
        let ch = b[i]
        assert(ch >= 48 && ch <= 57, str_cat2("Invalid integer: ", t))
        v = v * 10 + (ch - 48)
        i = i + 1
    }
    if neg != 0 { return 0 - v }
    return v
}

fn str_list_new(cap0: int) -> StrList {
    mut cap = cap0
    if cap < 8 { cap = 8 }
    return StrList {
        pool: buf_new(cap * 16),
        offs: i64_buf(cap),
        lens: i64_buf(cap),
        count: 0,
        cap: cap
    }
}

fn str_list_push(mut l: StrList, s: str) {
    if l.count >= l.cap {
        let nc = l.cap * 2
        mut no = i64_buf(nc)
        mut nl = i64_buf(nc)
        for i in irange(0, l.count) {
            no[i] = l.offs[i]
            nl[i] = l.lens[i]
        }
        l.offs = no
        l.lens = nl
        l.cap = nc
    }
    l.offs[l.count] = l.pool.len
    l.lens[l.count] = len(s)
    buf_str(l.pool, s)
    l.count = l.count + 1
    return 0
}

fn str_list_get(l: StrList, idx: int) -> str {
    let n = l.lens[idx]
    if n <= 0 { return "" }
    return io_string(l.pool.data, l.offs[idx], n)
}

fn str_list_push_ws(mut l: StrList, s: str) {
    let n = len(s)
    if n == 0 { return 0 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        while i < n && (b[i] == 32 || b[i] == 9) { i = i + 1 }
        if i >= n { break }
        let start = i
        while i < n && b[i] != 32 && b[i] != 9 { i = i + 1 }
        str_list_push(l, io_string(b, start, i - start))
    }
    return 0
}

fn join_path(a: str, b: str) -> str {
    if len(a) == 0 { return b }
    if len(b) == 0 { return a }
    mut ba = u8_buf(len(a))
    u8_write_str(ba, 0, a)
    if ba[len(a) - 1] == 47 { return str_cat2(a, b) }
    return str_cat3(a, "/", b)
}

fn dirname(p: str) -> str {
    let n = len(p)
    if n == 0 { return "." }
    mut b = u8_buf(n)
    u8_write_str(b, 0, p)
    mut last = -1
    for i in irange(0, n) {
        if b[i] == 47 { last = i }
    }
    if last < 0 { return "." }
    if last == 0 { return "/" }
    return io_string(b, 0, last)
}

fn read_all(path: str) -> Buf {
    let st = io_stat(path, 0)
    assert(st >= 0, str_cat2("Failed to stat file: ", path))
    mut out = buf_new(st + 64)
    if st == 0 { return out }
    let fd = io_open(path, 0)
    assert(fd >= 0, str_cat2("Failed to open file: ", path))
    mut pos = 0
    while pos < st {
        let got = io_read(fd, out.data, pos, st - pos)
        assert(got > 0, str_cat2("Short read: ", path))
        pos = pos + got
    }
    io_close(fd)
    out.len = st
    return out
}

fn write_all(path: str, data: u8_buf, n: int) {
    let fd = io_open(path, 5)
    assert(fd >= 0, str_cat2("Failed to open for write: ", path))
    assert(io_truncate(fd, 0) == 0, str_cat2("Failed to truncate: ", path))
    mut pos = 0
    while pos < n {
        let wrote = io_write(fd, data, pos, n - pos)
        assert(wrote > 0, str_cat2("Short write: ", path))
        pos = pos + wrote
    }
    assert(io_close(fd) == 0, str_cat2("Close failed: ", path))
    return 0
}

fn run_proc(cmd: Buf, out_p: str, err_p: str) -> int {
    let ofd = io_open(out_p, 5)
    assert(ofd >= 0, "Failed to open stdout capture")
    assert(io_truncate(ofd, 0) == 0, "Failed to truncate stdout capture")
    let efd = io_open(err_p, 5)
    assert(efd >= 0, "Failed to open stderr capture")
    assert(io_truncate(efd, 0) == 0, "Failed to truncate stderr capture")
    let rc = io_run(cmd.data, cmd.len, ofd, efd)
    io_close(ofd)
    io_close(efd)
    return rc
}

fn fail_msg(case_name: str, detail: str, out_b: Buf, err_b: Buf) {
    mut m = buf_new(512)
    buf_str(m, "FAIL [")
    buf_str(m, case_name)
    buf_str(m, "]: ")
    buf_str(m, detail)
    buf_byte(m, 10)
    buf_str(m, "--- stdout ---")
    buf_byte(m, 10)
    buf_slice(m, out_b.data, 0, out_b.len)
    buf_byte(m, 10)
    buf_str(m, "--- stderr ---")
    buf_byte(m, 10)
    buf_slice(m, err_b.data, 0, err_b.len)
    buf_byte(m, 10)
    io_write(2, m.data, 0, m.len)
    assert(0, str_cat2("Test failed: ", case_name))
    return 0
}

fn expand_vars(ctx: Ctx, s: str) -> str {
    mut r = str_replace_all(s, "${TMP}", ctx.tmp)
    r = str_replace_all(r, "${ROOT}", ctx.root)
    r = str_replace_all(r, "${BUILD}", ctx.build)
    return r
}

fn unescape_simple(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut out = buf_new(n)
    mut i = 0
    while i < n {
        if b[i] == 92 && i + 1 < n {
            let nx = b[i + 1]
            if nx == 110 { buf_byte(out, 10); i = i + 2 }
            else if nx == 114 { buf_byte(out, 13); i = i + 2 }
            else if nx == 116 { buf_byte(out, 9); i = i + 2 }
            else if nx == 34 { buf_byte(out, 34); i = i + 2 }
            else if nx == 92 { buf_byte(out, 92); i = i + 2 }
            else { buf_byte(out, b[i]); i = i + 1 }
        } else {
            buf_byte(out, b[i])
            i = i + 1
        }
    }
    return buf_to_str(out)
}

fn new_case() -> CaseSpec {
    return CaseSpec {
        name: "",
        mode: "",
        expect: "",
        has_expect: 0,
        expect_empty: 0,
        expected_rc: 0,
        flags: str_list_new(4),
        args: str_list_new(4),
        prefix: "",
        file_rel: "",
        do_check: 1,
        det: 0,
        no_space: 0,
        no_file: "",
        unlink_f: "",
        raw: 0,
        is_eval: 0,
        suffix_zero: 0,
        empty_stdout: 0,
        stdout_has: str_list_new(4),
        stderr_has: str_list_new(4),
        code: "",
        line_no: 0,
        msg: "",
        check_arch: 0,
        keep_nl: 0,
        body: buf_new(256)
    }
}

fn find_prefix(ctx: Ctx, name: str) -> str {
    for i in irange(0, ctx.prefixes.count) {
        if str_eq(str_list_get(ctx.prefixes, i), name) != 0 {
            return str_list_get(ctx.prefix_vals, i)
        }
    }
    assert(0, str_cat2("Unknown prefix: ", name))
    return ""
}

fn apply_kv(mut c: CaseSpec, k: str, v: str) {
    if str_eq(k, "case") != 0 { c.name = v }
    else if str_eq(k, "mode") != 0 { c.mode = v }
    else if str_eq(k, "expect") != 0 { c.expect = v; c.has_expect = 1 }
    else if str_eq(k, "expect_empty") != 0 { c.expect_empty = parse_int(v) }
    else if str_eq(k, "rc") != 0 { c.expected_rc = parse_int(v) }
    else if str_eq(k, "flags") != 0 { str_list_push_ws(c.flags, v) }
    else if str_eq(k, "args") != 0 { str_list_push_ws(c.args, v) }
    else if str_eq(k, "prefix") != 0 { c.prefix = v }
    else if str_eq(k, "file") != 0 { c.file_rel = v }
    else if str_eq(k, "check") != 0 { c.do_check = parse_int(v) }
    else if str_eq(k, "det") != 0 { c.det = parse_int(v) }
    else if str_eq(k, "no_space") != 0 { c.no_space = parse_int(v) }
    else if str_eq(k, "no_file") != 0 { c.no_file = v }
    else if str_eq(k, "unlink") != 0 { c.unlink_f = v }
    else if str_eq(k, "raw") != 0 { c.raw = parse_int(v) }
    else if str_eq(k, "eval") != 0 { c.is_eval = parse_int(v) }
    else if str_eq(k, "suffix") != 0 { c.suffix_zero = parse_int(v) }
    else if str_eq(k, "empty_stdout") != 0 { c.empty_stdout = parse_int(v) }
    else if str_eq(k, "stdout_has") != 0 { str_list_push(c.stdout_has, v) }
    else if str_eq(k, "stderr_has") != 0 { str_list_push(c.stderr_has, v) }
    else if str_eq(k, "code") != 0 { c.code = v }
    else if str_eq(k, "line") != 0 { c.line_no = parse_int(v) }
    else if str_eq(k, "msg") != 0 { c.msg = v }
    else if str_eq(k, "check_arch") != 0 { c.check_arch = parse_int(v) }
    else if str_eq(k, "keep_nl") != 0 { c.keep_nl = parse_int(v) }
    else { assert(0, str_cat2("Unknown case option: ", k)) }
    return 0
}

fn parse_header(mut c: CaseSpec, line: u8_buf, off: int, n: int) {
    // Line starts with "=== "
    mut p = off + 4
    let end = off + n
    while p < end {
        // Find next " | " or end
        mut seg_end = end
        mut j = p
        while j + 2 < end {
            if line[j] == 32 && line[j + 1] == 124 && line[j + 2] == 32 {
                seg_end = j
                break
            }
            j = j + 1
        }
        // Find first ':'
        mut colon = -1
        for m in irange(p, seg_end) {
            if line[m] == 58 { colon = m; break }
        }
        assert(colon > p, "Malformed directive segment (missing ':')")
        let k = str_trim(io_string(line, p, colon - p))
        let v = str_trim(io_string(line, colon + 1, seg_end - (colon + 1)))
        apply_kv(c, k, v)
        if seg_end == end { break }
        p = seg_end + 3
    }
    return 0
}

fn build_source_buf(ctx: Ctx, c: CaseSpec) -> Buf {
    if len(c.file_rel) > 0 {
        return read_all(join_path(ctx.root, c.file_rel))
    }
    mut body_len = c.body.len
    if c.keep_nl == 0 && body_len > 0 && c.body.data[body_len - 1] == 10 {
        body_len = body_len - 1
    }
    mut out = buf_new(body_len + 128)
    if len(c.prefix) > 0 {
        buf_str(out, find_prefix(ctx, c.prefix))
        buf_byte(out, 10)
    }
    buf_slice(out, c.body.data, 0, body_len)
    if c.suffix_zero != 0 {
        buf_byte(out, 10)
        buf_byte(out, 48)
        buf_byte(out, 10)
    }
    return out
}

fn cmd_add_flags(mut cmd: Buf, ctx: Ctx, flags: StrList) {
    for i in irange(0, flags.count) {
        buf_cstr(cmd, expand_vars(ctx, str_list_get(flags, i)))
    }
    return 0
}

fn cmd_add_args(mut cmd: Buf, ctx: Ctx, args: StrList) {
    for i in irange(0, args.count) {
        buf_cstr(cmd, expand_vars(ctx, str_list_get(args, i)))
    }
    return 0
}

fn check_substrings(case_name: str, label: str, hay: Buf, list: StrList, out_b: Buf, err_b: Buf) {
    for i in irange(0, list.count) {
        let needle = unescape_simple(str_list_get(list, i))
        if len(needle) > 0 && u8_find(hay.data, 0, hay.len, needle) < 0 {
            fail_msg(case_name, str_cat3("missing ", label, str_cat2(" substring: ", needle)), out_b, err_b)
        }
    }
    return 0
}

fn check_output(c: CaseSpec, rc: int, out_b: Buf, err_b: Buf, label: str) {
    if rc != c.expected_rc {
        mut d = buf_new(128)
        buf_str(d, label)
        buf_str(d, " expected rc=")
        buf_int(d, c.expected_rc)
        buf_str(d, " got rc=")
        buf_int(d, rc)
        fail_msg(c.name, buf_to_str(d), out_b, err_b)
    }
    if c.expect_empty != 0 {
        if out_b.len != 0 {
            fail_msg(c.name, str_cat2(label, " expected empty stdout"), out_b, err_b)
        }
    } else if c.has_expect != 0 {
        let want = unescape_simple(c.expect)
        mut got = ""
        if c.raw != 0 {
            got = buf_to_str(out_b)
        } else {
            got = str_trim_buf(out_b)
        }
        if str_eq(got, want) == 0 {
            fail_msg(c.name, str_cat3(label, " stdout mismatch, want=", str_cat3("[", want, str_cat3("] got=[", got, "]"))), out_b, err_b)
        }
    }
    check_substrings(c.name, str_cat2(label, " stdout"), out_b, c.stdout_has, out_b, err_b)
    check_substrings(c.name, str_cat2(label, " stderr"), err_b, c.stderr_has, out_b, err_b)
    return 0
}

fn check_no_file(ctx: Ctx, c: CaseSpec, out_b: Buf, err_b: Buf, label: str) {
    if len(c.no_file) > 0 {
        let p = join_path(ctx.tmp, c.no_file)
        if io_stat(p, 0) >= 0 {
            fail_msg(c.name, str_cat3(label, " unexpectedly created file: ", p), out_b, err_b)
        }
    }
    return 0
}

// --- Minimal JSON helpers for diag / panic checks ---
fn json_skip_ws(b: u8_buf, n: int, pos0: int) -> int {
    mut p = pos0
    while p < n && (b[p] == 32 || b[p] == 9 || b[p] == 10 || b[p] == 13) { p = p + 1 }
    return p
}

fn json_find_key_val_pos(b: u8_buf, n: int, key: str) -> int {
    mut pat = buf_new(len(key) + 4)
    buf_byte(pat, 34)
    buf_str(pat, key)
    buf_byte(pat, 34)
    let kpos = u8_find(b, 0, n, buf_to_str(pat))
    if kpos < 0 { return -1 }
    mut p = json_skip_ws(b, n, kpos + pat.len)
    if p >= n || b[p] != 58 { return -1 }
    return json_skip_ws(b, n, p + 1)
}

fn json_read_str_at(b: u8_buf, n: int, pos: int) -> str {
    if pos < 0 || pos >= n || b[pos] != 34 { return "" }
    mut p = pos + 1
    mut out = buf_new(64)
    while p < n {
        let ch = b[p]
        if ch == 92 && p + 1 < n {
            let nx = b[p + 1]
            if nx == 110 { buf_byte(out, 10) }
            else if nx == 114 { buf_byte(out, 13) }
            else if nx == 116 { buf_byte(out, 9) }
            else { buf_byte(out, nx) }
            p = p + 2
        } else if ch == 34 {
            return buf_to_str(out)
        } else {
            buf_byte(out, ch)
            p = p + 1
        }
    }
    return ""
}

fn json_read_int_at(b: u8_buf, n: int, pos: int) -> int {
    if pos < 0 || pos >= n { return -1 }
    mut p = pos
    mut neg = 0
    if b[p] == 45 { neg = 1; p = p + 1 }
    if p >= n || b[p] < 48 || b[p] > 57 { return -1 }
    mut v = 0
    while p < n && b[p] >= 48 && b[p] <= 57 {
        v = v * 10 + (b[p] - 48)
        p = p + 1
    }
    if neg != 0 { return 0 - v }
    return v
}

fn check_single_json_line(err_b: Buf, case_name: str, out_b: Buf) -> Buf {
    let trimmed = str_trim_buf(err_b)
    if len(trimmed) == 0 {
        fail_msg(case_name, "expected single JSON line on stderr, got empty", out_b, err_b)
    }
    mut tb = buf_new(len(trimmed))
    buf_str(tb, trimmed)
    if u8_find_byte(tb.data, 0, tb.len, 10) >= 0 {
        fail_msg(case_name, "expected single JSON line on stderr, got multiple lines", out_b, err_b)
    }
    if tb.data[0] != 123 || tb.data[tb.len - 1] != 125 {
        fail_msg(case_name, "stderr line is not a JSON object", out_b, err_b)
    }
    return tb
}

fn verify_diag_json(err_b: Buf, out_b: Buf, c: CaseSpec, src_len: int, label: str) {
    let jb = check_single_json_line(err_b, c.name, out_b)
    let code_v = json_read_str_at(jb.data, jb.len, json_find_key_val_pos(jb.data, jb.len, "code"))
    let sev_v = json_read_str_at(jb.data, jb.len, json_find_key_val_pos(jb.data, jb.len, "severity"))
    let msg_v = json_read_str_at(jb.data, jb.len, json_find_key_val_pos(jb.data, jb.len, "message"))
    let hlp_v = json_read_str_at(jb.data, jb.len, json_find_key_val_pos(jb.data, jb.len, "help"))
    let ln_v = json_read_int_at(jb.data, jb.len, json_find_key_val_pos(jb.data, jb.len, "line"))
    let col_v = json_read_int_at(jb.data, jb.len, json_find_key_val_pos(jb.data, jb.len, "column"))
    let bs_v = json_read_int_at(jb.data, jb.len, json_find_key_val_pos(jb.data, jb.len, "byte_start"))
    let be_v = json_read_int_at(jb.data, jb.len, json_find_key_val_pos(jb.data, jb.len, "byte_end"))

    if str_eq(code_v, c.code) == 0 {
        fail_msg(c.name, str_cat3(label, " JSON code mismatch: ", code_v), out_b, err_b)
    }
    if str_eq(sev_v, "error") == 0 {
        fail_msg(c.name, str_cat3(label, " JSON severity != error: ", sev_v), out_b, err_b)
    }
    if ln_v != c.line_no {
        fail_msg(c.name, str_cat2(label, " JSON line mismatch"), out_b, err_b)
    }
    if col_v < 1 || bs_v < 0 || bs_v > be_v || be_v > src_len {
        fail_msg(c.name, str_cat2(label, " JSON span out of range"), out_b, err_b)
    }
    if len(msg_v) == 0 || len(hlp_v) == 0 {
        fail_msg(c.name, str_cat2(label, " JSON message/help empty"), out_b, err_b)
    }
    return 0
}

// --- Execution modes ---
fn run_jit_aot_file(ctx: Ctx, c: CaseSpec, script_path: str) {
    if len(c.unlink_f) > 0 { io_unlink(join_path(ctx.tmp, c.unlink_f)) }

    if c.do_check != 0 {
        mut cc = buf_new(256)
        buf_cstr(cc, ctx.rush)
        buf_cstr(cc, "--check")
        cmd_add_flags(cc, ctx, c.flags)
        buf_cstr(cc, script_path)
        let rc = run_proc(cc, ctx.out_p, ctx.err_p)
        let ob = read_all(ctx.out_p)
        let eb = read_all(ctx.err_p)
        if rc != 0 { fail_msg(c.name, "--check failed", ob, eb) }
        check_no_file(ctx, c, ob, eb, "--check")
    }

    // --emit-asm #1
    mut ea1 = buf_new(256)
    buf_cstr(ea1, ctx.rush)
    buf_cstr(ea1, "--emit-asm")
    cmd_add_flags(ea1, ctx, c.flags)
    buf_cstr(ea1, script_path)
    let rc_e1 = run_proc(ea1, ctx.asm1_p, ctx.err_p)
    let asm1 = read_all(ctx.asm1_p)
    let err_e1 = read_all(ctx.err_p)
    if rc_e1 != 0 { fail_msg(c.name, "--emit-asm failed", asm1, err_e1) }
    if asm1.len < 5 || u8_eq(asm1.data, 0, 5, ".text") == 0 {
        fail_msg(c.name, "--emit-asm output does not start with .text", asm1, err_e1)
    }
    check_no_file(ctx, c, asm1, err_e1, "--emit-asm")
    if c.no_space != 0 && u8_find(asm1.data, 0, asm1.len, ".space") >= 0 {
        fail_msg(c.name, "--emit-asm unexpectedly contains .space", asm1, err_e1)
    }

    if c.det != 0 {
        let rc_e2 = run_proc(ea1, ctx.asm2_p, ctx.err_p)
        let asm2 = read_all(ctx.asm2_p)
        let err_e2 = read_all(ctx.err_p)
        if rc_e2 != 0 { fail_msg(c.name, "second --emit-asm failed", asm2, err_e2) }
        if buf_eq(asm1, asm2) == 0 {
            fail_msg(c.name, "--emit-asm is not deterministic", asm2, err_e2)
        }
    }

    // clang link AOT
    mut cl = buf_new(512)
    buf_cstr(cl, "/usr/bin/clang")
    buf_cstr(cl, "-arch")
    buf_cstr(cl, "arm64")
    buf_cstr(cl, "-Wl,-dead_strip")
    buf_cstr(cl, ctx.asm1_p)
    buf_cstr(cl, ctx.aot_obj)
    buf_cstr(cl, ctx.lib_a)
    buf_cstr(cl, "-o")
    buf_cstr(cl, ctx.exe_p)
    let rc_cl = run_proc(cl, ctx.out_p, ctx.err_p)
    if rc_cl != 0 {
        fail_msg(c.name, "clang AOT link failed", read_all(ctx.out_p), read_all(ctx.err_p))
    }

    // JIT run
    if len(c.unlink_f) > 0 { io_unlink(join_path(ctx.tmp, c.unlink_f)) }
    mut cj = buf_new(256)
    buf_cstr(cj, ctx.rush)
    cmd_add_flags(cj, ctx, c.flags)
    buf_cstr(cj, script_path)
    if c.args.count > 0 {
        buf_cstr(cj, "--")
        cmd_add_args(cj, ctx, c.args)
    }
    let rc_j = run_proc(cj, ctx.out_p, ctx.err_p)
    let oj = read_all(ctx.out_p)
    let ej = read_all(ctx.err_p)
    check_output(c, rc_j, oj, ej, "JIT")

    // AOT run
    if len(c.unlink_f) > 0 { io_unlink(join_path(ctx.tmp, c.unlink_f)) }
    mut ca = buf_new(256)
    buf_cstr(ca, ctx.exe_p)
    cmd_add_args(ca, ctx, c.args)
    let rc_a = run_proc(ca, ctx.out_p, ctx.err_p)
    let oa = read_all(ctx.out_p)
    let ea = read_all(ctx.err_p)
    check_output(c, rc_a, oa, ea, "AOT")
    if buf_eq(oj, oa) == 0 {
        fail_msg(c.name, "JIT and AOT stdout differ", oa, ea)
    }
    if len(c.unlink_f) > 0 { io_unlink(join_path(ctx.tmp, c.unlink_f)) }
    return 0
}

fn gen_wide_stress(path: str) {
    mut b = buf_new(600000)
    buf_str(b, "fn wide(n) {mut total=0")
    buf_byte(b, 10)
    buf_str(b, "if n {for j in irange(0,n) {")
    buf_byte(b, 10)
    for i in irange(0, 50000) {
        buf_str(b, "total+=1")
        buf_byte(b, 10)
    }
    buf_str(b, "}}")
    buf_byte(b, 10)
    buf_str(b, "return total}")
    buf_byte(b, 10)
    buf_str(b, "fn run(n) {return n || wide(0)}")
    buf_byte(b, 10)
    buf_str(b, "run(1)+wide(0)+wide(2)")
    buf_byte(b, 10)
    write_all(path, b.data, b.len)
    return 0
}

fn gen_spec_stress(path: str) {
    mut b = buf_new(131072)
    for i in irange(0, 300) {
        buf_str(b, "struct S")
        buf_int(b, i)
        buf_str(b, " {x:int}")
        buf_byte(b, 10)
    }
    for i in irange(0, 2100) {
        buf_str(b, "fn q")
        buf_int(b, i)
        buf_str(b, "(x) {return x+")
        buf_int(b, i)
        buf_str(b, "}")
        buf_byte(b, 10)
    }
    buf_str(b, "struct Big { padding: int, x: int }")
    buf_byte(b, 10)
    buf_str(b, "fn read(a,b,c,d,e,f,g,h) {return a.x + h[1].x}")
    buf_byte(b, 10)
    buf_str(b, "let s = S299{x:11}")
    buf_byte(b, 10)
    buf_str(b, "let t = Big{padding:101,x:22}")
    buf_byte(b, 10)
    buf_str(b, "let sa = array(3,S299{x:11})")
    buf_byte(b, 10)
    buf_str(b, "let ta = array(2,Big{padding:101,x:22})")
    buf_byte(b, 10)
    buf_str(b, "q2099(read(s,0,0,0,0,0,0,sa)+read(t,0,0,0,0,0,0,sa)+read(s,0,0,0,0,0,0,ta))")
    buf_byte(b, 10)
    write_all(path, b.data, b.len)
    return 0
}

fn run_jit_only(ctx: Ctx, c: CaseSpec) {
    let src = build_source_buf(ctx, c)
    mut cmd = buf_new(256)
    buf_cstr(cmd, ctx.rush)
    cmd_add_flags(cmd, ctx, c.flags)
    if c.is_eval != 0 {
        buf_cstr(cmd, "-e")
        buf_cstr(cmd, buf_to_str(src))
    } else {
        write_all(ctx.script_p, src.data, src.len)
        buf_cstr(cmd, ctx.script_p)
    }
    if c.args.count > 0 {
        buf_cstr(cmd, "--")
        cmd_add_args(cmd, ctx, c.args)
    }
    let rc = run_proc(cmd, ctx.out_p, ctx.err_p)
    check_output(c, rc, read_all(ctx.out_p), read_all(ctx.err_p), "JIT")
    return 0
}

fn run_fail_cmd(ctx: Ctx, c: CaseSpec, mode_flag: str, src: Buf, label: str) {
    mut cmd = buf_new(256)
    buf_cstr(cmd, ctx.rush)
    cmd_add_flags(cmd, ctx, c.flags)
    if len(mode_flag) > 0 { buf_cstr(cmd, mode_flag) }
    if c.is_eval != 0 {
        buf_cstr(cmd, "-e")
        buf_cstr(cmd, buf_to_str(src))
    } else {
        write_all(ctx.script_p, src.data, src.len)
        buf_cstr(cmd, ctx.script_p)
    }
    let rc = run_proc(cmd, ctx.out_p, ctx.err_p)
    let ob = read_all(ctx.out_p)
    let eb = read_all(ctx.err_p)
    if rc == 0 { fail_msg(c.name, str_cat2(label, " unexpectedly succeeded (rc=0)"), ob, eb) }
    if c.empty_stdout != 0 && ob.len != 0 {
        fail_msg(c.name, str_cat2(label, " expected empty stdout on failure"), ob, eb)
    }
    check_no_file(ctx, c, ob, eb, label)
    check_substrings(c.name, str_cat2(label, " stderr"), eb, c.stderr_has, ob, eb)
    return 0
}

// Source nested far deeper than the compiler's own stack: it must be refused, not overflow.
fn run_fail_deep(ctx: Ctx, c: CaseSpec) {
    let depth = 200000
    mut src = buf_new(depth * 2 + 64)
    for i in irange(0, depth) { buf_str(src, "(") }
    buf_str(src, "1")
    for i in irange(0, depth) { buf_str(src, ")") }
    run_fail_cmd(ctx, c, "--check", src, "deep --check")
    run_fail_cmd(ctx, c, "--emit-asm", src, "deep --emit-asm")
    return 0
}

fn run_diag(ctx: Ctx, c: CaseSpec) {
    let src = build_source_buf(ctx, c)
    let src_s = buf_to_str(src)

    // 1. Human --check
    mut c1 = buf_new(256)
    buf_cstr(c1, ctx.rush)
    buf_cstr(c1, "--check")
    cmd_add_flags(c1, ctx, c.flags)
    buf_cstr(c1, "-e")
    buf_cstr(c1, src_s)
    let rc1 = run_proc(c1, ctx.out_p, ctx.err_p)
    let o1 = read_all(ctx.out_p)
    let e1 = read_all(ctx.err_p)
    if rc1 == 0 { fail_msg(c.name, "diag human unexpectedly succeeded", o1, e1) }
    let e1_s = buf_to_str(e1)
    if str_contains(e1_s, str_cat3("error[", c.code, "]:")) == 0 {
        fail_msg(c.name, str_cat2("missing error code header: ", c.code), o1, e1)
    }
    mut line_hdr = buf_new(32)
    buf_str(line_hdr, "line ")
    buf_int(line_hdr, c.line_no)
    buf_str(line_hdr, ", column ")
    if str_contains(e1_s, buf_to_str(line_hdr)) == 0 {
        fail_msg(c.name, str_cat2("missing line header: ", buf_to_str(line_hdr)), o1, e1)
    }
    mut gutter = buf_new(16)
    buf_int(gutter, c.line_no)
    buf_str(gutter, " | ")
    if str_contains(e1_s, buf_to_str(gutter)) == 0 {
        fail_msg(c.name, str_cat2("missing gutter: ", buf_to_str(gutter)), o1, e1)
    }
    if str_contains(e1_s, "^") == 0 { fail_msg(c.name, "missing caret '^'", o1, e1) }
    if str_contains(e1_s, " = help: ") == 0 { fail_msg(c.name, "missing ' = help: '", o1, e1) }

    // 2. --error-format json --check
    mut c2 = buf_new(256)
    buf_cstr(c2, ctx.rush)
    buf_cstr(c2, "--error-format")
    buf_cstr(c2, "json")
    buf_cstr(c2, "--check")
    cmd_add_flags(c2, ctx, c.flags)
    buf_cstr(c2, "-e")
    buf_cstr(c2, src_s)
    let rc2 = run_proc(c2, ctx.out_p, ctx.err_p)
    let o2 = read_all(ctx.out_p)
    let e2 = read_all(ctx.err_p)
    if rc2 == 0 { fail_msg(c.name, "diag json unexpectedly succeeded", o2, e2) }
    verify_diag_json(e2, o2, c, src.len, "--error-format json")

    // 3. --ai
    mut c3 = buf_new(256)
    buf_cstr(c3, ctx.rush)
    buf_cstr(c3, "--ai")
    cmd_add_flags(c3, ctx, c.flags)
    buf_cstr(c3, "-e")
    buf_cstr(c3, src_s)
    let rc3 = run_proc(c3, ctx.out_p, ctx.err_p)
    let o3 = read_all(ctx.out_p)
    let e3 = read_all(ctx.err_p)
    if rc3 == 0 { fail_msg(c.name, "diag --ai unexpectedly succeeded", o3, e3) }
    verify_diag_json(e3, o3, c, src.len, "--ai")
    return 0
}

fn run_panic(ctx: Ctx, c: CaseSpec) {
    let src_s = buf_to_str(build_source_buf(ctx, c))
    // 1. Human panic
    mut c1 = buf_new(256)
    buf_cstr(c1, ctx.rush)
    buf_cstr(c1, "-e")
    buf_cstr(c1, src_s)
    let rc1 = run_proc(c1, ctx.out_p, ctx.err_p)
    let o1 = read_all(ctx.out_p)
    let e1 = read_all(ctx.err_p)
    if rc1 == 0 { fail_msg(c.name, "panic unexpectedly succeeded", o1, e1) }
    let e1_s = buf_to_str(e1)
    if str_contains(e1_s, str_cat2("panic: ", c.msg)) == 0 {
        fail_msg(c.name, "missing panic message", o1, e1)
    }
    mut prev = 0
    for i in irange(0, c.stderr_has.count) {
        let fr = unescape_simple(str_list_get(c.stderr_has, i))
        let idx = str_find_from(e1_s, prev, fr)
        if idx < 0 { fail_msg(c.name, str_cat2("missing or out-of-order frame: ", fr), o1, e1) }
        prev = idx + len(fr)
    }

    // 2. --ai and --error-format json
    for mode_i in irange(0, 2) {
        mut cj = buf_new(256)
        buf_cstr(cj, ctx.rush)
        if mode_i == 0 {
            buf_cstr(cj, "--ai")
        } else {
            buf_cstr(cj, "--error-format")
            buf_cstr(cj, "json")
        }
        buf_cstr(cj, "-e")
        buf_cstr(cj, src_s)
        let rcj = run_proc(cj, ctx.out_p, ctx.err_p)
        let oj = read_all(ctx.out_p)
        let ej = read_all(ctx.err_p)
        if rcj == 0 { fail_msg(c.name, "panic JSON unexpectedly succeeded", oj, ej) }
        let jb = check_single_json_line(ej, c.name, oj)
        let sev = json_read_str_at(jb.data, jb.len, json_find_key_val_pos(jb.data, jb.len, "severity"))
        let msg = json_read_str_at(jb.data, jb.len, json_find_key_val_pos(jb.data, jb.len, "message"))
        if str_eq(sev, "panic") == 0 || str_eq(msg, c.msg) == 0 {
            fail_msg(c.name, "panic JSON severity/message mismatch", oj, ej)
        }
        if str_contains(buf_to_str(jb), "inner") == 0 || str_contains(buf_to_str(jb), "outer") == 0 || str_contains(buf_to_str(jb), "<main>") == 0 {
            fail_msg(c.name, "panic JSON missing frames", oj, ej)
        }
    }
    return 0
}

fn run_x64(ctx: Ctx, c: CaseSpec) {
    let src_s = buf_to_str(build_source_buf(ctx, c))
    mut ce = buf_new(256)
    buf_cstr(ce, ctx.rush)
    buf_cstr(ce, "--target=x86_64")
    buf_cstr(ce, "--emit-asm")
    buf_cstr(ce, "-e")
    buf_cstr(ce, src_s)
    let rc_e = run_proc(ce, ctx.asm1_p, ctx.err_p)
    if rc_e != 0 {
        fail_msg(c.name, "x86_64 --emit-asm failed", read_all(ctx.asm1_p), read_all(ctx.err_p))
    }
    mut cl = buf_new(256)
    buf_cstr(cl, "/usr/bin/clang")
    buf_cstr(cl, "-arch")
    buf_cstr(cl, "x86_64")
    buf_cstr(cl, ctx.asm1_p)
    buf_cstr(cl, ctx.x64_driver)
    buf_cstr(cl, ctx.x64_print)
    buf_cstr(cl, "-o")
    buf_cstr(cl, ctx.exe_p)
    let rc_c = run_proc(cl, ctx.out_p, ctx.err_p)
    if rc_c != 0 {
        fail_msg(c.name, "clang -arch x86_64 failed", read_all(ctx.out_p), read_all(ctx.err_p))
    }
    if c.check_arch != 0 {
        mut cf = buf_new(128)
        buf_cstr(cf, "/usr/bin/file")
        buf_cstr(cf, ctx.exe_p)
        let rc_f = run_proc(cf, ctx.out_p, ctx.err_p)
        let of = read_all(ctx.out_p)
        if rc_f != 0 || u8_find(of.data, 0, of.len, "x86_64") < 0 {
            fail_msg(c.name, "file output missing x86_64", of, read_all(ctx.err_p))
        }
    }
    mut cr = buf_new(128)
    buf_cstr(cr, ctx.exe_p)
    let rc_r = run_proc(cr, ctx.out_p, ctx.err_p)
    check_output(c, rc_r, read_all(ctx.out_p), read_all(ctx.err_p), "x64")
    return 0
}

fn dispatch_case(mut ctx: Ctx, c: CaseSpec) {
    if str_eq(c.mode, "jit_aot") != 0 {
        let src = build_source_buf(ctx, c)
        write_all(ctx.script_p, src.data, src.len)
        run_jit_aot_file(ctx, c, ctx.script_p)
    } else if str_eq(c.mode, "aot_stress_wide") != 0 {
        gen_wide_stress(ctx.script_p)
        run_jit_aot_file(ctx, c, ctx.script_p)
    } else if str_eq(c.mode, "aot_stress_spec") != 0 {
        gen_spec_stress(ctx.script_p)
        run_jit_aot_file(ctx, c, ctx.script_p)
    } else if str_eq(c.mode, "jit") != 0 {
        run_jit_only(ctx, c)
    } else if str_eq(c.mode, "fail_check") != 0 {
        run_fail_cmd(ctx, c, "--check", build_source_buf(ctx, c), "--check")
    } else if str_eq(c.mode, "fail_deep") != 0 {
        run_fail_deep(ctx, c)
    } else if str_eq(c.mode, "fail_emit") != 0 {
        run_fail_cmd(ctx, c, "--emit-asm", build_source_buf(ctx, c), "--emit-asm")
    } else if str_eq(c.mode, "fail_both") != 0 {
        let src = build_source_buf(ctx, c)
        run_fail_cmd(ctx, c, "--check", src, "--check")
        run_fail_cmd(ctx, c, "--emit-asm", src, "--emit-asm")
    } else if str_eq(c.mode, "assert_fail") != 0 {
        mut ca = buf_new(256)
        buf_cstr(ca, ctx.rush)
        cmd_add_flags(ca, ctx, c.flags)
        buf_cstr(ca, "-e")
        buf_cstr(ca, buf_to_str(build_source_buf(ctx, c)))
        let rc = run_proc(ca, ctx.out_p, ctx.err_p)
        let oa = read_all(ctx.out_p)
        let ea = read_all(ctx.err_p)
        if rc != 1 { fail_msg(c.name, "assert_fail expected rc=1", oa, ea) }
        check_substrings(c.name, "stderr", ea, c.stderr_has, oa, ea)
    } else if str_eq(c.mode, "diag") != 0 {
        run_diag(ctx, c)
    } else if str_eq(c.mode, "panic") != 0 {
        run_panic(ctx, c)
    } else if str_eq(c.mode, "inspect_json") != 0 {
        mut ci = buf_new(256)
        buf_cstr(ci, ctx.rush)
        buf_cstr(ci, "--inspect-json")
        buf_cstr(ci, "-e")
        buf_cstr(ci, buf_to_str(build_source_buf(ctx, c)))
        let rc = run_proc(ci, ctx.out_p, ctx.err_p)
        let oi = read_all(ctx.out_p)
        let ei = read_all(ctx.err_p)
        if rc != 0 { fail_msg(c.name, "--inspect-json failed", oi, ei) }
        check_substrings(c.name, "stdout", oi, c.stdout_has, oi, ei)
    } else if str_eq(c.mode, "disasm") != 0 {
        mut cd = buf_new(256)
        buf_cstr(cd, ctx.rush)
        buf_cstr(cd, "--disasm")
        buf_cstr(cd, "-e")
        buf_cstr(cd, buf_to_str(build_source_buf(ctx, c)))
        let rc = run_proc(cd, ctx.out_p, ctx.err_p)
        let od = read_all(ctx.out_p)
        let ed = read_all(ctx.err_p)
        if rc != 0 { fail_msg(c.name, "--disasm failed", od, ed) }
        check_substrings(c.name, "stdout", od, c.stdout_has, od, ed)
    } else if str_eq(c.mode, "jit_x64") != 0 {
        run_jit_only(ctx, c)
        run_x64(ctx, c)
    } else if str_eq(c.mode, "x64") != 0 {
        run_x64(ctx, c)
    } else if str_eq(c.mode, "fail_x64") != 0 {
        mut cx = buf_new(256)
        buf_cstr(cx, ctx.rush)
        buf_cstr(cx, "--target=x86_64")
        buf_cstr(cx, "--emit-asm")
        buf_cstr(cx, "-e")
        buf_cstr(cx, buf_to_str(build_source_buf(ctx, c)))
        let rc = run_proc(cx, ctx.out_p, ctx.err_p)
        if rc == 0 { fail_msg(c.name, "fail_x64 unexpectedly succeeded", read_all(ctx.out_p), read_all(ctx.err_p)) }
    } else {
        assert(0, str_cat3("Unknown mode '", c.mode, str_cat2("' in case ", c.name)))
    }
    ctx.passed = ctx.passed + 1
    return 0
}

fn finish_block(mut ctx: Ctx, kind: int, pfx_name: str, cur: CaseSpec) {
    if kind == 1 {
        mut blen = cur.body.len
        if blen > 0 && cur.body.data[blen - 1] == 10 { blen = blen - 1 }
        str_list_push(ctx.prefixes, pfx_name)
        str_list_push(ctx.prefix_vals, io_string(cur.body.data, 0, blen))
    } else if kind == 2 {
        dispatch_case(ctx, cur)
    }
    return 0
}

fn run_suite(mut ctx: Ctx, suite_path: str) {
    let content = read_all(suite_path)
    mut pos = 0
    mut kind = 0
    mut pfx_name = ""
    mut cur = new_case()

    while pos < content.len {
        mut eol = u8_find_byte(content.data, pos, content.len, 10)
        mut line_end = eol
        mut next_pos = eol + 1
        if eol < 0 {
            line_end = content.len
            next_pos = content.len
        }
        let line_len = line_end - pos
        if line_len >= 4 && u8_eq(content.data, pos, 4, "=== ") != 0 {
            finish_block(ctx, kind, pfx_name, cur)
            if line_len >= 12 && u8_eq(content.data, pos, 12, "=== prefix: ") != 0 {
                kind = 1
                pfx_name = str_trim(io_string(content.data, pos + 12, line_len - 12))
                cur = new_case()
            } else {
                kind = 2
                pfx_name = ""
                cur = new_case()
                parse_header(cur, content.data, pos, line_len)
            }
        } else {
            if kind != 0 {
                buf_slice(cur.body, content.data, pos, line_len)
                buf_byte(cur.body, 10)
            }
        }
        pos = next_pos
    }
    finish_block(ctx, kind, pfx_name, cur)
    return 0
}

assert(io_argc() >= 2, "Usage: rush --io tests/rush/harness.r -- <build_dir> <suite.cases>")
let src_real = io_realpath(io_source())
let root_dir = dirname(dirname(dirname(src_real)))
let build_dir = io_realpath(io_arg(0))
assert(len(build_dir) > 0, "Failed to resolve build dir")
let suite_path = io_arg(1)

mut rnd = u8_buf(8)
assert(io_random(rnd, 0, 8) == 0, "io_random failed")
mut hxb = u8_buf(16); u8_write_str(hxb, 0, "0123456789abcdef")
mut tmp_b = buf_new(128)
buf_str(tmp_b, "/tmp/rush_harness_")
for ri in irange(0, 8) {
    buf_byte(tmp_b, hxb[(rnd[ri] >> 4) & 15])
    buf_byte(tmp_b, hxb[rnd[ri] & 15])
}
let tmp_dir = buf_to_str(tmp_b)
assert(io_mkdir(tmp_dir) == 0, "Failed to create temp dir")

mut ctx = Ctx {
    root: root_dir,
    build: build_dir,
    rush: join_path(build_dir, "rush"),
    aot_obj: join_path(build_dir, "obj/aot_main.o"),
    lib_a: join_path(build_dir, "librush_asm.a"),
    x64_print: join_path(root_dir, "src/native/x86_64/print.s"),
    x64_driver: join_path(root_dir, "src/compiler/x64/driver.s"),
    tmp: tmp_dir,
    script_p: join_path(tmp_dir, "script.r"),
    asm1_p: join_path(tmp_dir, "out1.s"),
    asm2_p: join_path(tmp_dir, "out2.s"),
    exe_p: join_path(tmp_dir, "app"),
    out_p: join_path(tmp_dir, "stdout.txt"),
    err_p: join_path(tmp_dir, "stderr.txt"),
    prefixes: str_list_new(8),
    prefix_vals: str_list_new(8),
    passed: 0
}

run_suite(ctx, suite_path)

mut rm_cmd = buf_new(256)
buf_cstr(rm_cmd, "/bin/rm")
buf_cstr(rm_cmd, "-rf")
buf_cstr(rm_cmd, tmp_dir)
io_run(rm_cmd.data, rm_cmd.len, -1, -1)

mut ok = buf_new(256)
buf_str(ok, suite_path)
buf_str(ok, ": ")
buf_int(ok, ctx.passed)
buf_str(ok, "/")
buf_int(ok, ctx.passed)
buf_str(ok, " cases passed")
buf_byte(ok, 10)
io_write(1, ok.data, 0, ok.len)
0
