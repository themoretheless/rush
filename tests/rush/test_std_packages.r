// Pure Rush replacement for tests/py/test_std_packages.py.
// Runs workspace list/check, parallel JIT (and optional --aot) tests for all 20
// workspace packages, and check builds for all 8 sub-packages.
//
// Usage:
//   build/rush --io --threads 8 tests/rush/test_std_packages.r -- <build_dir> [--aot | --aot-x86_64]

struct Buf { data: u8_buf, len: int, cap: int }
struct StrList { pool: Buf, offs: i64_buf, lens: i64_buf, count: int, cap: int }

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
    buf_grow(b, 24)
    b.len = b.len + u8_write_int(b.data, b.len, val0)
    return 0
}

fn buf_to_str(b: Buf) -> str {
    if b.len <= 0 { return "" }
    return io_string(b.data, 0, b.len)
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
    buf_str(out, a); buf_str(out, b)
    return buf_to_str(out)
}

fn str_cat3(a: str, b: str, c: str) -> str {
    mut out = buf_new(len(a) + len(b) + len(c) + 1)
    buf_str(out, a); buf_str(out, b); buf_str(out, c)
    return buf_to_str(out)
}

fn str_trim_buf(b: Buf) -> str {
    mut lo = 0
    while lo < b.len && (b.data[lo] == 32 || b.data[lo] == 9 || b.data[lo] == 10 || b.data[lo] == 13) { lo = lo + 1 }
    mut hi = b.len
    while hi > lo && (b.data[hi - 1] == 32 || b.data[hi - 1] == 9 || b.data[hi - 1] == 10 || b.data[hi - 1] == 13) { hi = hi - 1 }
    if hi <= lo { return "" }
    return io_string(b.data, lo, hi - lo)
}

fn str_replace_char(s: str, from_ch: int, to_ch: int) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    for i in irange(0, n) {
        if b[i] == from_ch { b[i] = to_ch }
    }
    return io_string(b, 0, n)
}

fn str_list_new(cap0: int) -> StrList {
    mut cap = cap0
    if cap < 8 { cap = 8 }
    return StrList { pool: buf_new(cap * 16), offs: i64_buf(cap), lens: i64_buf(cap), count: 0, cap: cap }
}

fn str_list_push(mut l: StrList, s: str) {
    if l.count >= l.cap {
        let nc = l.cap * 2
        mut no = i64_buf(nc)
        mut nl = i64_buf(nc)
        for i in irange(0, l.count) { no[i] = l.offs[i]; nl[i] = l.lens[i] }
        l.offs = no; l.lens = nl; l.cap = nc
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
    for i in irange(0, n) { if b[i] == 47 { last = i } }
    if last <= 0 { return "/" }
    return io_string(b, 0, last)
}

fn basename(p: str) -> str {
    let n = len(p)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, p)
    mut last = -1
    for i in irange(0, n) { if b[i] == 47 { last = i } }
    if last < 0 { return p }
    return io_string(b, last + 1, n - (last + 1))
}

fn read_all(path: str) -> Buf {
    let st = io_stat(path, 0)
    assert(st >= 0, str_cat2("Failed to stat: ", path))
    mut out = buf_new(st + 64)
    if st == 0 { return out }
    let fd = io_open(path, 0)
    assert(fd >= 0, str_cat2("Failed to open: ", path))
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
        let w = io_write(fd, data, pos, n - pos)
        assert(w > 0, str_cat2("Short write: ", path))
        pos = pos + w
    }
    assert(io_close(fd) == 0, str_cat2("Close failed: ", path))
    return 0
}

fn copy_file(src: str, dst: str) {
    let b = read_all(src)
    write_all(dst, b.data, b.len)
    return 0
}

fn run_cap(cmd: Buf, out_p: str, err_p: str) -> int {
    let ofd = io_open(out_p, 5)
    assert(ofd >= 0, "open stdout failed")
    assert(io_truncate(ofd, 0) == 0, "trunc stdout failed")
    let efd = io_open(err_p, 5)
    assert(efd >= 0, "open stderr failed")
    assert(io_truncate(efd, 0) == 0, "trunc stderr failed")
    let rc = io_run(cmd.data, cmd.len, ofd, efd)
    io_close(ofd)
    io_close(efd)
    return rc
}

fn env_cwd(cwd: str) -> Buf {
    mut a = buf_new(512)
    buf_cstr(a, "/usr/bin/env")
    buf_cstr(a, "-C")
    buf_cstr(a, cwd)
    return a
}

fn find_openssl() -> str {
    if io_stat("/opt/homebrew/bin/openssl", 1) >= 0 { return "/opt/homebrew/bin/openssl" }
    let path_env = io_env("PATH")
    if len(path_env) > 0 {
        mut pb = u8_buf(len(path_env))
        u8_write_str(pb, 0, path_env)
        mut pos = 0
        while pos < len(path_env) {
            mut end = u8_find_byte(pb, pos, len(path_env), 58)
            if end < 0 { end = len(path_env) }
            if end > pos {
                let cand = join_path(io_string(pb, pos, end - pos), "openssl")
                if io_stat(cand, 1) >= 0 { return cand }
            }
            pos = end + 1
        }
    }
    return "/usr/bin/openssl"
}

fn print_err(label: str, out_p: str, err_p: str) {
    let ob = read_all(out_p)
    let eb = read_all(err_p)
    mut m = buf_new(512)
    buf_str(m, "FAIL: "); buf_str(m, label); buf_byte(m, 10)
    buf_str(m, "--- stdout ---"); buf_byte(m, 10)
    buf_slice(m, ob.data, 0, ob.len); buf_byte(m, 10)
    buf_str(m, "--- stderr ---"); buf_byte(m, 10)
    buf_slice(m, eb.data, 0, eb.len); buf_byte(m, 10)
    io_write(2, m.data, 0, m.len)
    return 0
}

fn test_one_pkg(root: str, build: str, tmp: str, subdir: str, do_aot: int, cert: str, key: str) -> int {
    let pkg_dir = join_path(root, subdir)
    let name = basename(pkg_dir)
    let is_http = str_eq(name, "http")
    let rush_bin = join_path(build, "rush")
    let test_src = join_path(pkg_dir, "tests/test.r")
    if io_stat(test_src, 0) < 0 { return 1 }

    let cache_dir = join_path(tmp, str_cat2("cache_", name))
    let lib_r = join_path(tmp, str_cat2(name, "_lib.r"))
    let combined = join_path(tmp, str_cat2(name, "_test.r"))
    let work_j = join_path(tmp, str_cat3("work_", name, "_jit"))
    let out_j = join_path(work_j, "out.txt")
    let err_j = join_path(work_j, "err.txt")
    io_mkdir(work_j)

    // 1. Bundle library via `rush pkg`
    mut cb = env_cwd(root)
    buf_cstr(cb, rush_bin); buf_cstr(cb, "pkg")
    buf_cstr(cb, "--manifest-dir"); buf_cstr(cb, pkg_dir)
    buf_cstr(cb, "--cache-dir"); buf_cstr(cb, cache_dir)
    buf_cstr(cb, "bundle"); buf_cstr(cb, "--emit-program"); buf_cstr(cb, lib_r)
    if run_cap(cb, out_j, err_j) != 0 {
        print_err(str_cat2(name, " bundle"), out_j, err_j)
        return 1
    }

    // Concatenate lib + tests/test.r
    let lib_b = read_all(lib_r)
    let tst_b = read_all(test_src)
    mut full = buf_new(lib_b.len + tst_b.len + 4)
    buf_slice(full, lib_b.data, 0, lib_b.len)
    buf_byte(full, 10)
    buf_slice(full, tst_b.data, 0, tst_b.len)
    write_all(combined, full.data, full.len)

    // 2. JIT
    mut cj = env_cwd(work_j)
    buf_cstr(cj, rush_bin); buf_cstr(cj, "--io"); buf_cstr(cj, "--threads"); buf_cstr(cj, "4"); buf_cstr(cj, combined)
    if is_http != 0 {
        let wc = join_path(work_j, "tls_cert.pem")
        let wk = join_path(work_j, "tls_key.pem")
        copy_file(cert, wc)
        copy_file(key, wk)
        buf_cstr(cj, "--"); buf_cstr(cj, wc); buf_cstr(cj, wk)
    }
    if str_eq(name, "airbug") != 0 {
        buf_cstr(cj, "--")
        buf_cstr(cj, "--check-events")
        buf_cstr(cj, rush_bin)
        buf_cstr(cj, combined)
    }
    let rc_j = run_cap(cj, out_j, err_j)
    if rc_j != 0 || str_eq(str_trim_buf(read_all(out_j)), "0") == 0 {
        print_err(str_cat2(name, " JIT"), out_j, err_j)
        return 1
    }

    // 3. Optional AOT
    if do_aot != 0 {
        let work_a = join_path(tmp, str_cat3("work_", name, "_aot"))
        let out_a = join_path(work_a, "out.txt")
        let err_a = join_path(work_a, "err.txt")
        let asm_p = join_path(work_a, str_cat2(name, ".s"))
        let exe_p = join_path(work_a, str_cat2(name, "_aot"))
        io_mkdir(work_a)

        mut ce = env_cwd(work_a)
        buf_cstr(ce, rush_bin); buf_cstr(ce, "--io"); buf_cstr(ce, "--emit-asm"); buf_cstr(ce, combined)
        if run_cap(ce, asm_p, err_a) != 0 {
            print_err(str_cat2(name, " emit-asm"), asm_p, err_a)
            return 1
        }
        mut cl = env_cwd(work_a)
        let x64 = do_aot == 2
        let arch = if x64 { "x86_64" } else { "arm64" }
        let entry = if x64 { "aot_main.o" } else { "obj/aot_main.o" }
        let compiler = if x64 { io_env("RUSH_TEST_CLANG") } else { "/usr/bin/clang" }
        buf_cstr(cl, compiler); buf_cstr(cl, "-arch"); buf_cstr(cl, arch)
        buf_cstr(cl, asm_p)
        buf_cstr(cl, join_path(build, entry))
        buf_cstr(cl, join_path(build, "librush_asm.a"))
        buf_cstr(cl, "-o"); buf_cstr(cl, exe_p)
        if run_cap(cl, out_a, err_a) != 0 {
            print_err(str_cat2(name, " clang"), out_a, err_a)
            return 1
        }
        mut ca = env_cwd(work_a)
        buf_cstr(ca, exe_p)
        if is_http != 0 {
            let wc2 = join_path(work_a, "tls_cert.pem")
            let wk2 = join_path(work_a, "tls_key.pem")
            copy_file(cert, wc2)
            copy_file(key, wk2)
            buf_cstr(ca, wc2); buf_cstr(ca, wk2)
        }
        if str_eq(name, "airbug") != 0 {
            buf_cstr(ca, "--check-events")
            buf_cstr(ca, rush_bin)
            buf_cstr(ca, exe_p)
        }
        let rc_a = run_cap(ca, out_a, err_a)
        if rc_a != 0 || str_eq(str_trim_buf(read_all(out_a)), "0") == 0 {
            print_err(str_cat2(name, " AOT"), out_a, err_a)
            return 1
        }
    }
    return 0
}

fn check_one_subpkg(root: str, build: str, tmp: str, sub_rel: str) -> int {
    let sub_dir = join_path(root, sub_rel)
    let slug = str_replace_char(sub_rel, 47, 95)
    let cache_dir = join_path(tmp, str_cat2("cache_sub_", slug))
    let work_dir = join_path(tmp, str_cat2("work_sub_", slug))
    io_mkdir(work_dir)
    let prog_r = join_path(work_dir, str_cat2(slug, ".r"))
    let out_p = join_path(work_dir, "out.txt")
    let err_p = join_path(work_dir, "err.txt")

    mut cb = env_cwd(root)
    buf_cstr(cb, join_path(build, "rush")); buf_cstr(cb, "pkg")
    buf_cstr(cb, "--manifest-dir"); buf_cstr(cb, sub_dir)
    buf_cstr(cb, "--cache-dir"); buf_cstr(cb, cache_dir)
    buf_cstr(cb, "bundle"); buf_cstr(cb, "--emit-program"); buf_cstr(cb, prog_r)
    if run_cap(cb, out_p, err_p) != 0 {
        print_err(str_cat2(sub_rel, " bundle"), out_p, err_p)
        return 1
    }
    mut ck = env_cwd(work_dir)
    buf_cstr(ck, join_path(build, "rush"))
    buf_cstr(ck, "--io"); buf_cstr(ck, "--check"); buf_cstr(ck, prog_r)
    if run_cap(ck, out_p, err_p) != 0 {
        print_err(str_cat2(sub_rel, " check"), out_p, err_p)
        return 1
    }
    return 0
}

// Parse args
mut build_arg = "build"
mut do_aot = 0
for i in irange(0, io_argc()) {
    let a = io_arg(i)
    if str_eq(a, "--aot") != 0 { do_aot = 1 }
    else if str_eq(a, "--aot-x86_64") != 0 { do_aot = 2 }
    else { build_arg = a }
}

let src_real = io_realpath(io_source())
let root = dirname(dirname(dirname(src_real)))
let build = io_realpath(build_arg)
assert(len(build) > 0, "Failed to resolve build dir")

let rush_bin = join_path(build, "rush")
let pkg_bin = join_path(build, "libexec/pkg")
assert(io_stat(rush_bin, 0) >= 0, "missing build/rush")
assert(io_stat(pkg_bin, 0) >= 0, "missing build/libexec/pkg")

mut tmp_b = buf_new(128)
buf_str(tmp_b, "/tmp/rush_std_pkgs_")
buf_int(tmp_b, io_now_ms())
buf_byte(tmp_b, 95)
buf_int(tmp_b, io_serial())
let tmp = buf_to_str(tmp_b)
assert(io_mkdir(tmp) == 0, "mkdir tmp failed")
let cache_dir = join_path(tmp, "cache")
let main_out = join_path(tmp, "main_out.txt")
let main_err = join_path(tmp, "main_err.txt")

// 1. workspace list
mut cl = env_cwd(root)
buf_cstr(cl, rush_bin); buf_cstr(cl, "pkg")
buf_cstr(cl, "--manifest-dir"); buf_cstr(cl, root)
buf_cstr(cl, "--cache-dir"); buf_cstr(cl, cache_dir)
buf_cstr(cl, "workspace"); buf_cstr(cl, "list")
assert(run_cap(cl, main_out, main_err) == 0, "workspace list failed")

let ws_buf = read_all(main_out)
mut pkgs = str_list_new(24)
mut pos = 0
while pos < ws_buf.len {
    mut eol = u8_find_byte(ws_buf.data, pos, ws_buf.len, 10)
    if eol < 0 { eol = ws_buf.len }
    mut lo = pos
    while lo < eol && (ws_buf.data[lo] == 32 || ws_buf.data[lo] == 9) { lo = lo + 1 }
    if lo < eol {
        mut sp = lo
        while sp < eol && ws_buf.data[sp] != 32 && ws_buf.data[sp] != 9 { sp = sp + 1 }
        str_list_push(pkgs, io_string(ws_buf.data, lo, sp - lo))
    }
    pos = eol + 1
}
assert(pkgs.count == 20, "expected 20 workspace packages")

// 2. workspace check
mut cc = env_cwd(root)
buf_cstr(cc, rush_bin); buf_cstr(cc, "pkg")
buf_cstr(cc, "--manifest-dir"); buf_cstr(cc, root)
buf_cstr(cc, "--cache-dir"); buf_cstr(cc, cache_dir)
buf_cstr(cc, "workspace"); buf_cstr(cc, "check")
if run_cap(cc, main_out, main_err) != 0 {
    print_err("workspace check", main_out, main_err)
    assert(0, "workspace check failed")
}

// 3. Ephemeral TLS cert for http package tests
let cert = join_path(tmp, "tls_cert.pem")
let key = join_path(tmp, "tls_key.pem")
let openssl_bin = find_openssl()
mut co = env_cwd(tmp)
buf_cstr(co, openssl_bin)
buf_cstr(co, "req"); buf_cstr(co, "-x509"); buf_cstr(co, "-newkey"); buf_cstr(co, "ec")
buf_cstr(co, "-pkeyopt"); buf_cstr(co, "ec_paramgen_curve:prime256v1")
buf_cstr(co, "-nodes"); buf_cstr(co, "-keyout"); buf_cstr(co, key); buf_cstr(co, "-out"); buf_cstr(co, cert)
buf_cstr(co, "-days"); buf_cstr(co, "1"); buf_cstr(co, "-subj"); buf_cstr(co, "/CN=localhost")
buf_cstr(co, "-addext"); buf_cstr(co, "subjectAltName=IP:127.0.0.1,DNS:localhost")
if run_cap(co, main_out, main_err) != 0 {
    print_err("openssl req", main_out, main_err)
    assert(0, "openssl cert generation failed")
}

// 4. LPT order: put packages/http first so it launches immediately
mut ordered = str_list_new(24)
for i in irange(0, pkgs.count) {
    let sd = str_list_get(pkgs, i)
    if str_eq(basename(sd), "http") != 0 { str_list_push(ordered, sd) }
}
for i in irange(0, pkgs.count) {
    let sd = str_list_get(pkgs, i)
    if str_eq(basename(sd), "http") == 0 { str_list_push(ordered, sd) }
}

mut subpkgs = str_list_new(8)
str_list_push(subpkgs, "packages/http/bench")
str_list_push(subpkgs, "packages/json/bench")
str_list_push(subpkgs, "packages/time/bench")
str_list_push(subpkgs, "packages/uuid/bench")
str_list_push(subpkgs, "packages/yaml/bench")
str_list_push(subpkgs, "packages/serde/cli")
str_list_push(subpkgs, "packages/di/cli")
str_list_push(subpkgs, "packages/hub/cli")

struct JobEnv {
    root: str,
    build: str,
    tmp: str,
    cert: str,
    key: str,
    do_aot: int,
    ordered: StrList,
    subpkgs: StrList,
    failures: atomic_i64
}

fn run_one_job(env: JobEnv, idx: int) -> int {
    if idx < env.ordered.count {
        if test_one_pkg(env.root, env.build, env.tmp, str_list_get(env.ordered, idx), env.do_aot, env.cert, env.key) != 0 {
            env.failures.add(1)
        }
    } else {
        if check_one_subpkg(env.root, env.build, env.tmp, str_list_get(env.subpkgs, idx - env.ordered.count)) != 0 {
            env.failures.add(1)
        }
    }
    return 0
}

// 5. Parallel worker pool across all 20 packages + 8 sub-packages
let total = ordered.count + subpkgs.count
let env = JobEnv {
    root: root,
    build: build,
    tmp: tmp,
    cert: cert,
    key: key,
    do_aot: do_aot,
    ordered: ordered,
    subpkgs: subpkgs,
    failures: atomic_i64(0)
}
par_for(0, total, idx => {
    run_one_job(env, idx)
})

mut rm_cmd = buf_new(256)
buf_cstr(rm_cmd, "/bin/rm"); buf_cstr(rm_cmd, "-rf"); buf_cstr(rm_cmd, tmp)
io_run(rm_cmd.data, rm_cmd.len, -1, -1)

assert(env.failures.load() == 0, "One or more workspace package tests failed")

mut msg = buf_new(128)
buf_str(msg, "All ")
buf_int(msg, env.ordered.count)
buf_str(msg, " packages and ")
buf_int(msg, env.subpkgs.count)
buf_str(msg, " sub-packages passed (")
if do_aot != 0 { buf_str(msg, "JIT+AOT") } else { buf_str(msg, "JIT") }
buf_str(msg, ")")
buf_byte(msg, 10)
io_write(1, msg.data, 0, msg.len)
0
