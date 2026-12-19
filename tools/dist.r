// Pure Rush replacement for tools/dist.py.
// Builds a deterministic macOS arm64 CLI tarball and verifies it relocated in /tmp.
//
// Usage:
//   build/rush --io tools/dist.r -- <build_dir>

struct Buf {
    data: u8_buf,
    len: int,
    cap: int
}

struct Entries {
    pool: Buf,
    tab: i64_buf,
    count: int,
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

fn buf_zeros(mut b: Buf, n: int) {
    if n <= 0 { return 0 }
    buf_grow(b, n)
    for i in irange(0, n) {
        b.data[b.len + i] = 0
    }
    b.len = b.len + n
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
    if val0 == (1 << 63) {
        buf_str(b, "-9223372036854775808")
        return 0
    }
    mut v = val0
    if v < 0 {
        buf_byte(b, 45)
        v = 0 - v
    }
    mut tmp = u8_buf(32)
    mut k = 0
    while v > 0 {
        tmp[k] = 48 + (v % 10)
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

fn str_ends(s: str, sfx: str) -> int {
    let n = len(s)
    let m = len(sfx)
    if m == 0 { return 1 }
    if n < m { return 0 }
    mut found = 0
    region {
        mut bs = u8_buf(n)
        u8_write_str(bs, 0, s)
        found = u8_eq(bs, n - m, m, sfx)
    }
    return found
}

fn str_contains(s: str, needle: str) -> int {
    let n = len(s)
    let m = len(needle)
    if m == 0 { return 1 }
    if m > n { return 0 }
    mut found = 0
    region {
        mut b = u8_buf(n)
        u8_write_str(b, 0, s)
        if u8_find(b, 0, n, needle) >= 0 { found = 1 }
    }
    return found
}

fn str_cat2(a: str, b: str) -> str {
    mut buf = buf_new(len(a) + len(b) + 1)
    buf_str(buf, a)
    buf_str(buf, b)
    return buf_to_str(buf)
}

fn join_path(a: str, b: str) -> str {
    mut buf = buf_new(len(a) + len(b) + 2)
    buf_str(buf, a)
    buf_byte(buf, 47)
    buf_str(buf, b)
    return buf_to_str(buf)
}

fn is_ws(ch: int) -> int {
    if ch == 32 || ch == 9 || ch == 10 || ch == 13 || ch == 11 || ch == 12 { return 1 }
    return 0
}

fn trim_str(b: Buf) -> str {
    mut s = 0
    mut e = b.len
    while s < e && is_ws(b.data[s]) != 0 { s = s + 1 }
    while e > s && is_ws(b.data[e - 1]) != 0 { e = e - 1 }
    if e <= s { return "" }
    return io_string(b.data, s, e - s)
}

fn read_file_all(path: str) -> Buf {
    let sz = io_stat(path, 0)
    assert(sz >= 0, "Failed to stat input file")
    let fd = io_open(path, 0)
    assert(fd >= 0, "Failed to open input file")
    mut b = buf_new(sz + 1)
    mut done = 0
    while done < sz {
        let got = io_read(fd, b.data, done, sz - done)
        assert(got > 0, "Short read from input file")
        done = done + got
    }
    io_close(fd)
    b.len = done
    return b
}

fn write_bytes_all(path: str, data: u8_buf, n: int) {
    let fd = io_open(path, 5)
    assert(fd >= 0, "Failed to open output file")
    assert(io_truncate(fd, 0) == 0, "Failed to truncate output file")
    mut done = 0
    while done < n {
        let put = io_write(fd, data, done, n - done)
        assert(put > 0, "Short write to output file")
        done = done + put
    }
    assert(io_close(fd) == 0, "Failed to close output file")
    return 0
}

fn slice_cmp(a: u8_buf, aoff: int, alen: int, b: u8_buf, boff: int, blen: int) -> int {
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

fn buf_replace_all(src: Buf, needle: str, repl: str) -> Buf {
    let nlen = len(needle)
    mut out = buf_new(src.len + 256)
    mut i = 0
    while i < src.len {
        if i + nlen <= src.len && u8_eq(src.data, i, nlen, needle) != 0 {
            buf_str(out, repl)
            i = i + nlen
        } else {
            buf_byte(out, src.data[i])
            i = i + 1
        }
    }
    return out
}

fn resolve_root() -> str {
    let src = io_source()
    if len(src) > 0 {
        let real = io_realpath(src)
        let n = len(real)
        let suffix = "/tools/dist.r"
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

fn validate_version(v: str) {
    let n = len(v)
    assert(n >= 5, "Invalid VERSION")
    mut b = u8_buf(n)
    u8_write_str(b, 0, v)
    mut parts = 0
    mut pos = 0
    while pos <= n {
        mut end = pos
        while end < n && b[end] != 46 { end = end + 1 }
        let plen = end - pos
        assert(plen >= 1, "Invalid VERSION")
        if plen > 1 { assert(b[pos] != 48, "Invalid VERSION") }
        for i in irange(pos, end) {
            let ch = b[i]
            assert(ch >= 48 && ch <= 57, "Invalid VERSION")
        }
        parts = parts + 1
        if end == n { break }
        pos = end + 1
    }
    assert(parts == 3, "Invalid VERSION")
    return 0
}

fn entries_new(cap: int) -> Entries {
    return Entries { pool: buf_new(16384), tab: i64_buf(cap * 4), count: 0, cap: cap }
}

fn entries_add(mut e: Entries, key: str, src: str) {
    assert(e.count < e.cap, "Too many archive entries")
    let st = io_stat(src, 1)
    assert(st >= 0 && (st & 61440) == 32768, "Unexpected input (missing or not regular file)")
    let idx = e.count * 4
    let ko = e.pool.len
    buf_str(e.pool, key)
    let kl = e.pool.len - ko
    let so = e.pool.len
    buf_str(e.pool, src)
    let sl = e.pool.len - so
    e.tab[idx + 0] = ko
    e.tab[idx + 1] = kl
    e.tab[idx + 2] = so
    e.tab[idx + 3] = sl
    e.count = e.count + 1
    return 0
}

fn listdir_all(path: str) -> Buf {
    mut cap = 4096
    while cap <= 1048576 {
        mut b = u8_buf(cap)
        let n = io_listdir(path, b)
        if n >= 0 {
            return Buf { data: b, len: n, cap: cap }
        }
        assert(n == -34, "io_listdir failed")
        cap = cap * 2
    }
    assert(0, "Directory listing exceeded 1 MiB")
    return buf_new(64)
}

fn entries_add_glob(mut e: Entries, root: str, rel_dir: str, ext: str) {
    let abs_dir = join_path(root, rel_dir)
    let listing = listdir_all(abs_dir)
    mut p = 0
    while p < listing.len {
        let dtype = listing.data[p]
        let ns = p + 1
        mut ne = ns
        while ne < listing.len && listing.data[ne] != 0 { ne = ne + 1 }
        let fname = io_string(listing.data, ns, ne - ns)
        if str_ends(fname, ext) != 0 {
            let rel_path = join_path(rel_dir, fname)
            let abs_path = join_path(root, rel_path)
            let st = io_stat(abs_path, 1)
            if st >= 0 && (st & 61440) == 32768 {
                entries_add(e, rel_path, abs_path)
            }
        }
        p = ne + 1
    }
    return 0
}

fn entries_add_pkg_rs_subdirs(mut e: Entries, root: str, rel_dir: str) {
    let abs_dir = join_path(root, rel_dir)
    let listing = listdir_all(abs_dir)
    mut p = 0
    while p < listing.len {
        let dtype = listing.data[p]
        let ns = p + 1
        mut ne = ns
        while ne < listing.len && listing.data[ne] != 0 { ne = ne + 1 }
        let fname = io_string(listing.data, ns, ne - ns)
        let sub_rel = join_path(rel_dir, fname)
        let sub_abs = join_path(root, sub_rel)
        let st = io_stat(sub_abs, 1)
        if dtype == 4 || (st >= 0 && (st & 61440) == 16384) {
            entries_add_glob(e, root, sub_rel, ".rs")
        }
        p = ne + 1
    }
    return 0
}

fn entries_sort(e: Entries) -> i64_buf {
    mut order = i64_buf(e.count + 1)
    for i in irange(0, e.count) { order[i] = i }
    for i in irange(1, e.count) {
        let key_idx = order[i]
        let kb = key_idx * 4
        mut j = i - 1
        while j >= 0 {
            let cur_idx = order[j]
            let cb = cur_idx * 4
            if slice_cmp(e.pool.data, e.tab[cb + 0], e.tab[cb + 1], e.pool.data, e.tab[kb + 0], e.tab[kb + 1]) > 0 {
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

fn write_octal(mut dst: u8_buf, off: int, width: int, val0: int) {
    mut v = val0
    mut i = width - 1
    while i >= 0 {
        dst[off + i] = 48 + (v & 7)
        v = v >> 3
        i = i - 1
    }
    return 0
}

fn write_tar_entry(mut tar: Buf, full_name: str, mode: int, payload: Buf) {
    let nlen = len(full_name)
    assert(nlen <= 100, "Tar entry name exceeds 100-byte USTAR limit")
    buf_grow(tar, 512 + payload.len + 512)
    let hdr = tar.len
    for i in irange(0, 512) { tar.data[hdr + i] = 0 }
    u8_write_str(tar.data, hdr, full_name)
    write_octal(tar.data, hdr + 100, 7, mode)
    tar.data[hdr + 107] = 0
    write_octal(tar.data, hdr + 108, 7, 0)
    tar.data[hdr + 115] = 0
    write_octal(tar.data, hdr + 116, 7, 0)
    tar.data[hdr + 123] = 0
    write_octal(tar.data, hdr + 124, 11, payload.len)
    tar.data[hdr + 135] = 0
    write_octal(tar.data, hdr + 136, 11, 0)
    tar.data[hdr + 147] = 0
    for i in irange(0, 8) { tar.data[hdr + 148 + i] = 32 }
    tar.data[hdr + 156] = 48
    u8_write_str(tar.data, hdr + 257, "ustar")
    tar.data[hdr + 262] = 0
    tar.data[hdr + 263] = 48
    tar.data[hdr + 264] = 48
    mut cksum = 0
    for i in irange(0, 512) { cksum = cksum + tar.data[hdr + i] }
    write_octal(tar.data, hdr + 148, 6, cksum)
    tar.data[hdr + 154] = 0
    tar.data[hdr + 155] = 32
    tar.len = tar.len + 512

    buf_slice(tar, payload.data, 0, payload.len)
    let rem = payload.len % 512
    if rem != 0 {
        buf_zeros(tar, 512 - rem)
    }
    return 0
}

fn format_hex32(digest: u8_buf) -> str {
    let hex = "0123456789abcdef"
    mut hb = u8_buf(16)
    u8_write_str(hb, 0, hex)
    mut out = u8_buf(64)
    for i in irange(0, 32) {
        let byte = digest[i]
        out[i * 2] = hb[(byte >> 4) & 15]
        out[i * 2 + 1] = hb[byte & 15]
    }
    return io_string(out, 0, 64)
}

fn build_archive(root: str, build: str, name: str) -> Buf {
    mut e = entries_new(128)
    entries_add(e, "bin/rush", join_path(build, "rush"))
    entries_add(e, "libexec/pkg", join_path(build, "libexec/pkg"))
    entries_add(e, "libexec/mcp", join_path(build, "libexec/mcp"))
    entries_add(e, "libexec/doctor", join_path(build, "libexec/doctor"))
    entries_add(e, "libexec/hub", join_path(build, "libexec/hub"))
    entries_add(e, "include/rush.h", join_path(root, "include/rush.h"))
    entries_add(e, "lib/aot_main.o", join_path(build, "obj/aot_main.o"))
    entries_add(e, "lib/librush_asm.a", join_path(build, "librush_asm.a"))
    entries_add(e, "README.md", join_path(root, "docs/DISTRIBUTION.md"))
    entries_add(e, "VERSION", join_path(root, "VERSION"))
    entries_add(e, "docs/PACKAGES.md", join_path(root, "docs/PACKAGES.md"))
    entries_add(e, "docs/STDLIB.md", join_path(root, "docs/STDLIB.md"))
    entries_add(e, "docs/stdlib.json", join_path(root, "docs/stdlib.json"))
    entries_add(e, "tests/rush/test_std_packages.r", join_path(root, "tests/rush/test_std_packages.r"))
    entries_add(e, "tests/rush/test_std.r", join_path(root, "tests/rush/test_std.r"))
    entries_add(e, "tests/rush/harness.r", join_path(root, "tests/rush/harness.r"))
    entries_add(e, "tests/rush/structures.r", join_path(root, "tests/rush/structures.r"))
    entries_add(e, "tests/rush/std_checks.r", join_path(root, "tests/rush/std_checks.r"))
    entries_add(e, "tools/std_api.r", join_path(root, "tools/std_api.r"))
    entries_add(e, "tools/pkg/Cargo.toml", join_path(root, "tools/pkg/Cargo.toml"))
    entries_add(e, "tools/pkg/Cargo.lock", join_path(root, "tools/pkg/Cargo.lock"))
    entries_add(e, "src/kernels/math_functions.inc", join_path(root, "src/kernels/math_functions.inc"))
    entries_add_glob(e, root, "examples", ".r")
    entries_add_glob(e, root, "std", ".r")
    entries_add_glob(e, root, "tools/pkg/src", ".rs")
    entries_add_pkg_rs_subdirs(e, root, "tools/pkg/src")

    let order = entries_sort(e)
    mut tar = buf_new(4194304)
    for i in irange(0, e.count) {
        let idx = order[i]
        let base = idx * 4
        let key = io_string(e.pool.data, e.tab[base + 0], e.tab[base + 1])
        let src = io_string(e.pool.data, e.tab[base + 2], e.tab[base + 3])
        mut content = read_file_all(src)
        if str_eq(key, "README.md") != 0 {
            content = buf_replace_all(content, "](", "](docs/")
        }
        if str_eq(key, "docs/STDLIB.md") != 0 {
            content = buf_replace_all(content, "[План развития](PLAN.md)", "[Пакеты и Git](PACKAGES.md)")
        }
        mut mode = 420
        if str_eq(key, "bin/rush") != 0 || str_eq(key, "libexec/pkg") != 0 || str_eq(key, "libexec/mcp") != 0 || str_eq(key, "libexec/doctor") != 0 || str_eq(key, "libexec/hub") != 0 {
            mode = 493
        }
        write_tar_entry(tar, join_path(name, key), mode, content)
    }
    buf_zeros(tar, 1024)

    mut gz = buf_new(tar.len + 65536)
    let gz_len = io_gzip(10, tar.data, 0, tar.len, gz.data)
    assert(gz_len > 0, "gzip compression failed")
    gz.len = gz_len
    return gz
}

fn check_md_file_links(parent: str, md_path: str) {
    let doc = read_file_all(md_path)
    mut i = 0
    while i < doc.len {
        if doc.data[i] == 91 {
            mut j = i + 1
            while j < doc.len && doc.data[j] != 93 { j = j + 1 }
            if j + 1 < doc.len && doc.data[j + 1] == 40 {
                let ls = j + 2
                mut le = ls
                while le < doc.len && doc.data[le] != 41 && doc.data[le] != 32 && doc.data[le] != 35 {
                    le = le + 1
                }
                if le > ls {
                    mut has_scheme = 0
                    mut k = ls
                    while k + 3 <= le {
                        if doc.data[k] == 58 && doc.data[k + 1] == 47 && doc.data[k + 2] == 47 {
                            has_scheme = 1
                        }
                        k = k + 1
                    }
                    if has_scheme == 0 {
                        let link = io_string(doc.data, ls, le - ls)
                        let resolved = join_path(parent, link)
                        assert(io_stat(resolved, 1) >= 0, str_cat2("Broken documentation link: ", link))
                    }
                }
                i = le + 1
            } else {
                i = j + 1
            }
        } else {
            i = i + 1
        }
    }
    return 0
}

fn check_md_links_dir(dir: str) {
    let listing = listdir_all(dir)
    mut p = 0
    while p < listing.len {
        let dtype = listing.data[p]
        let ns = p + 1
        mut ne = ns
        while ne < listing.len && listing.data[ne] != 0 { ne = ne + 1 }
        let fname = io_string(listing.data, ns, ne - ns)
        let full = join_path(dir, fname)
        let st = io_stat(full, 1)
        if dtype == 4 || (st >= 0 && (st & 61440) == 16384) {
            check_md_links_dir(full)
        } else {
            if str_ends(fname, ".md") != 0 && (st & 61440) == 32768 {
                check_md_file_links(dir, full)
            }
        }
        p = ne + 1
    }
    return 0
}

fn env_argv_start(cwd: str, home: str) -> Buf {
    mut a = buf_new(1024)
    buf_cstr(a, "/usr/bin/env")
    buf_cstr(a, "-C")
    buf_cstr(a, cwd)
    buf_cstr(a, str_cat2("RUSH_HOME=", home))
    return a
}

fn run_capture(out_path: str, cmd: Buf) -> str {
    let fd = io_open(out_path, 5)
    assert(fd >= 0, "Failed to open capture file")
    assert(io_truncate(fd, 0) == 0, "Failed to truncate capture file")
    let rc = io_run(cmd.data, cmd.len, fd, fd)
    io_close(fd)
    assert(rc == 0, "Relocated command failed")
    return trim_str(read_file_all(out_path))
}

fn run_raw_ok(cmd: Buf) {
    let rc = io_run(cmd.data, cmd.len, -1, -1)
    assert(rc == 0, "Helper command failed")
    return 0
}

fn verify_archive(artifact_path: str, name: str, version: str) {
    let ser = io_serial()
    let now = io_now_ms()
    mut tmp_b = buf_new(128)
    buf_str(tmp_b, "/tmp/Rush portable ")
    buf_int(tmp_b, now)
    buf_byte(tmp_b, 95)
    buf_int(tmp_b, ser)
    let dest = buf_to_str(tmp_b)
    let home = join_path(dest, ".home")
    let out_file = join_path(dest, ".out")
    assert(io_mkdir(dest) == 0, "Failed to create temp verification dir")
    assert(io_mkdir(home) == 0, "Failed to create temp RUSH_HOME")

    // 1. Extract archive with /usr/bin/tar
    mut c_tar = env_argv_start(dest, home)
    buf_cstr(c_tar, "/usr/bin/tar")
    buf_cstr(c_tar, "-xzf")
    buf_cstr(c_tar, artifact_path)
    run_capture(out_file, c_tar)

    let kit = join_path(dest, name)
    check_md_links_dir(kit)

    // Ensure bin/ contains only rush (no PATH collisions) and internal files live in libexec/ and lib/.
    assert(io_stat(join_path(kit, "bin/pkg"), 1) < 0, "Unexpected bin/pkg in distribution")
    assert(io_stat(join_path(kit, "bin/mcp"), 1) < 0, "Unexpected bin/mcp in distribution")
    assert(io_stat(join_path(kit, "bin/doctor"), 1) < 0, "Unexpected bin/doctor in distribution")
    assert(io_stat(join_path(kit, "bin/hub"), 1) < 0, "Unexpected bin/hub in distribution")
    assert(io_stat(join_path(kit, "libexec/pkg"), 1) >= 0, "Missing libexec/pkg in distribution")
    assert(io_stat(join_path(kit, "libexec/mcp"), 1) >= 0, "Missing libexec/mcp in distribution")
    assert(io_stat(join_path(kit, "libexec/doctor"), 1) >= 0, "Missing libexec/doctor in distribution")
    assert(io_stat(join_path(kit, "libexec/hub"), 1) >= 0, "Missing libexec/hub in distribution")
    assert(io_stat(join_path(kit, "include/rush.h"), 1) >= 0, "Missing include/rush.h in distribution")
    assert(io_stat(join_path(kit, "lib/librush_asm.a"), 1) >= 0, "Missing lib/librush_asm.a in distribution")
    assert(io_stat(join_path(kit, "lib/aot_main.o"), 1) >= 0, "Missing lib/aot_main.o in distribution")

    let cli = join_path(kit, "bin/rush")

    // 1b. Check relocated `rush doctor`
    mut c_doc = env_argv_start(kit, home)
    buf_cstr(c_doc, cli)
    buf_cstr(c_doc, "doctor")
    let got_doc = run_capture(out_file, c_doc)
    assert(str_contains(got_doc, "core toolchain OK") != 0, "Relocated rush doctor check failed")

    // 1c. Check relocated `rush hub --help`
    mut c_hub = env_argv_start(kit, home)
    buf_cstr(c_hub, cli)
    buf_cstr(c_hub, "hub")
    buf_cstr(c_hub, "--help")
    let got_hub = run_capture(out_file, c_hub)
    assert(str_contains(got_hub, "Usage: rush hub") != 0, "Relocated rush hub --help check failed")

    // 2. Check version
    mut c_ver = env_argv_start(dest, home)
    buf_cstr(c_ver, cli)
    buf_cstr(c_ver, "--version")
    let got_ver = run_capture(out_file, c_ver)
    assert(str_eq(got_ver, str_cat2("rush ", version)) != 0, "Mismatched toolchain version")

    // 3. Create geometry library and scene binary via `rush pkg`
    mut c_lib = env_argv_start(dest, home)
    buf_cstr(c_lib, cli); buf_cstr(c_lib, "pkg"); buf_cstr(c_lib, "new"); buf_cstr(c_lib, "--lib"); buf_cstr(c_lib, "geometry")
    run_capture(out_file, c_lib)
    mut lib_r = buf_new(128)
    buf_str(lib_r, "export fn geometry_answer() -> int { return 42 }")
    buf_byte(lib_r, 10)
    write_bytes_all(join_path(dest, "geometry/src/lib.r"), lib_r.data, lib_r.len)

    mut c_bin = env_argv_start(dest, home)
    buf_cstr(c_bin, cli); buf_cstr(c_bin, "pkg"); buf_cstr(c_bin, "new"); buf_cstr(c_bin, "--bin"); buf_cstr(c_bin, "scene")
    run_capture(out_file, c_bin)

    let app = join_path(dest, "scene")
    let toml_path = join_path(app, "Rush.toml")
    mut toml = read_file_all(toml_path)
    buf_byte(toml, 10)
    buf_str(toml, "[dependencies]")
    buf_byte(toml, 10)
    buf_str(toml, "geometry = { path = ")
    buf_byte(toml, 34)
    buf_str(toml, "../geometry")
    buf_byte(toml, 34)
    buf_str(toml, " }")
    buf_byte(toml, 10)
    write_bytes_all(toml_path, toml.data, toml.len)

    mut main_r = buf_new(128)
    buf_str(main_r, "use geometry")
    buf_byte(main_r, 10)
    buf_str(main_r, "use math")
    buf_byte(main_r, 10)
    buf_str(main_r, "vec3(geometry_answer(),1,2)*2")
    buf_byte(main_r, 10)
    write_bytes_all(join_path(app, "src/main.r"), main_r.data, main_r.len)

    // 4. sync, verify, run --offline via `rush pkg`
    mut c_sync = env_argv_start(app, home)
    buf_cstr(c_sync, cli); buf_cstr(c_sync, "pkg"); buf_cstr(c_sync, "sync")
    run_capture(out_file, c_sync)

    mut c_chk = env_argv_start(app, home)
    buf_cstr(c_chk, cli); buf_cstr(c_chk, "pkg"); buf_cstr(c_chk, "verify")
    run_capture(out_file, c_chk)

    mut c_run = env_argv_start(app, home)
    buf_cstr(c_run, cli); buf_cstr(c_run, "pkg"); buf_cstr(c_run, "run"); buf_cstr(c_run, "--offline")
    let run_out = run_capture(out_file, c_run)
    assert(str_eq(run_out, "vec3(84, 2, 4)") != 0, "Relocated package check failed")

    // 5. Symlinked CLI runs relocated math.r, --io script check, and `rush pkg --help`
    let link = join_path(dest, "rush")
    mut c_ln = buf_new(256)
    buf_cstr(c_ln, "/bin/ln"); buf_cstr(c_ln, "-s"); buf_cstr(c_ln, cli); buf_cstr(c_ln, link)
    run_raw_ok(c_ln)

    mut c_phelp = env_argv_start(app, home)
    buf_cstr(c_phelp, link); buf_cstr(c_phelp, "pkg"); buf_cstr(c_phelp, "--help")
    run_capture(out_file, c_phelp)

    mut c_math = env_argv_start(app, home)
    buf_cstr(c_math, link); buf_cstr(c_math, join_path(kit, "examples/math.r"))
    let math_out = run_capture(out_file, c_math)
    assert(str_eq(math_out, "6.324555") != 0, "Relocated math example failed")

    mut c_io = env_argv_start(app, home)
    buf_cstr(c_io, link); buf_cstr(c_io, "--io"); buf_cstr(c_io, "-e"); buf_cstr(c_io, "io_argc()")
    buf_cstr(c_io, "--"); buf_cstr(c_io, join_path(dest, "probe.txt"))
    let io_out = run_capture(out_file, c_io)
    assert(str_eq(io_out, "1") != 0, "Relocated --io check failed")

    // 6. Clean up temp dir
    mut c_rm = buf_new(256)
    buf_cstr(c_rm, "/bin/rm"); buf_cstr(c_rm, "-rf"); buf_cstr(c_rm, dest)
    run_raw_ok(c_rm)
    return 0
}

assert(io_argc() >= 1, "Usage: rush --io tools/dist.r -- <build_dir>")
let root = resolve_root()
let build = io_realpath(io_arg(0))
assert(len(build) > 0, "Failed to resolve build directory")
let version = trim_str(read_file_all(join_path(root, "VERSION")))
validate_version(version)

let name = str_cat2(str_cat2("rush-", version), "-macos-arm64")
let archive_name = str_cat2(name, ".tar.gz")
let gz = build_archive(root, build, name)

mut digest = u8_buf(32)
assert(io_sha256(gz.data, 0, gz.len, digest) == 0, "SHA-256 failed")
let checksum = format_hex32(digest)

mut stage_b = buf_new(256)
buf_str(stage_b, build)
buf_str(stage_b, "/.dist_stage_")
buf_int(stage_b, io_now_ms())
buf_byte(stage_b, 95)
buf_int(stage_b, io_serial())
let stage = buf_to_str(stage_b)
assert(io_mkdir(stage) == 0, "Failed to create stage dir")
let artifact_path = join_path(stage, archive_name)
write_bytes_all(artifact_path, gz.data, gz.len)

verify_archive(artifact_path, name, version)

let final_archive = join_path(build, archive_name)
assert(io_rename(artifact_path, final_archive) == 0, "Failed to publish archive")

mut sha_line = buf_new(256)
buf_str(sha_line, checksum)
buf_str(sha_line, "  ")
buf_str(sha_line, archive_name)
buf_byte(sha_line, 10)
let stage_sha = join_path(stage, str_cat2(archive_name, ".sha256"))
let final_sha = join_path(build, str_cat2(archive_name, ".sha256"))
write_bytes_all(stage_sha, sha_line.data, sha_line.len)
assert(io_rename(stage_sha, final_sha) == 0, "Failed to publish sha256")
assert(io_rmdir(stage) == 0, "Failed to remove stage dir")

mut msg = buf_new(256)
buf_str(msg, "Verified ")
buf_str(msg, archive_name)
buf_str(msg, " (")
buf_int(msg, gz.len)
buf_str(msg, " bytes) SHA-256 ")
buf_str(msg, checksum)
buf_byte(msg, 10)
io_write(1, msg.data, 0, msg.len)
0
