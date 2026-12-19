// Pure Rush replacement for tests/py/test_std.py (CLI/oracle/PNG/Airbug suites).
// Companion suites:
//   - tests/cases/std_diag.cases (diagnostics & visibility CLI checks)
//   - build/libexec/cabi (4 C ABI dylib checks via `rush cabi`)
//
// Usage:
//   build/rush --io --threads 4 tests/rush/test_std.r -- <build_dir>

use math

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
    b.data = nd; b.cap = nc
    return 0
}

fn buf_byte(mut b: Buf, ch: int) {
    buf_grow(b, 1); b.data[b.len] = ch; b.len = b.len + 1; return 0
}

fn buf_str(mut b: Buf, s: str) {
    let n = len(s)
    if n <= 0 { return 0 }
    buf_grow(b, n); u8_write_str(b.data, b.len, s); b.len = b.len + n; return 0
}

fn buf_line(mut b: Buf, s: str) { buf_str(b, s); buf_byte(b, 10); return 0 }
fn buf_cstr(mut b: Buf, s: str) { buf_str(b, s); buf_byte(b, 0); return 0 }
fn buf_qstr(mut b: Buf, s: str) { buf_byte(b, 34); buf_str(b, s); buf_byte(b, 34); return 0 }

fn buf_slice(mut b: Buf, src: u8_buf, off: int, n: int) {
    if n <= 0 { return 0 }
    buf_grow(b, n); buf_copy(b.data, b.len, src, off, n); b.len = b.len + n; return 0
}

fn buf_int(mut b: Buf, val0: int) {
    if val0 == 0 { buf_byte(b, 48); return 0 }
    mut v = val0
    if v < 0 { buf_byte(b, 45); v = 0 - v }
    mut tmp = u8_buf(32); mut k = 0
    while v > 0 { tmp[k] = 48 + (v % 10); v = v / 10; k = k + 1 }
    while k > 0 { k = k - 1; buf_byte(b, tmp[k]) }
    return 0
}

fn buf_f64(mut b: Buf, v: float) {
    mut tmp = u8_buf(48)
    let n = io_shortest(tmp, 0, v)
    assert(n > 0, "io_shortest failed")
    buf_slice(b, tmp, 0, n)
    return 0
}

fn buf_le32(mut b: Buf, v: int) {
    buf_byte(b, v & 255)
    buf_byte(b, (v >> 8) & 255)
    buf_byte(b, (v >> 16) & 255)
    buf_byte(b, (v >> 24) & 255)
    return 0
}

fn buf_le16(mut b: Buf, v: int) {
    buf_byte(b, v & 255)
    buf_byte(b, (v >> 8) & 255)
    return 0
}

fn buf_le64(mut b: Buf, v: int) {
    for i in irange(0, 8) { buf_byte(b, (v >> (i * 8)) & 255) }
    return 0
}

fn buf_f32(mut b: Buf, v: float) {
    buf_le32(b, io_bits32(v))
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
    mut ba = u8_buf(n); u8_write_str(ba, 0, a)
    return u8_eq(ba, 0, n, b)
}

fn str_cat2(a: str, b: str) -> str {
    mut out = buf_new(len(a) + len(b) + 1); buf_str(out, a); buf_str(out, b); return buf_to_str(out)
}

fn str_cat3(a: str, b: str, c: str) -> str {
    mut out = buf_new(len(a) + len(b) + len(c) + 1); buf_str(out, a); buf_str(out, b); buf_str(out, c); return buf_to_str(out)
}

fn str_trim(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n); u8_write_str(b, 0, s)
    mut lo = 0
    while lo < n && (b[lo] == 32 || b[lo] == 9 || b[lo] == 10 || b[lo] == 13) { lo = lo + 1 }
    mut hi = n
    while hi > lo && (b[hi - 1] == 32 || b[hi - 1] == 9 || b[hi - 1] == 10 || b[hi - 1] == 13) { hi = hi - 1 }
    if hi <= lo { return "" }
    return io_string(b, lo, hi - lo)
}

fn str_trim_buf(b: Buf) -> str {
    mut lo = 0
    while lo < b.len && (b.data[lo] == 32 || b.data[lo] == 9 || b.data[lo] == 10 || b.data[lo] == 13) { lo = lo + 1 }
    mut hi = b.len
    while hi > lo && (b.data[hi - 1] == 32 || b.data[hi - 1] == 9 || b.data[hi - 1] == 10 || b.data[hi - 1] == 13) { hi = hi - 1 }
    if hi <= lo { return "" }
    return io_string(b.data, lo, hi - lo)
}

fn str_contains(hay: str, needle: str) -> int {
    let nh = len(hay); let nn = len(needle)
    if nn == 0 { return 1 }
    if nh < nn { return 0 }
    mut b = u8_buf(nh); u8_write_str(b, 0, hay)
    return u8_find(b, 0, nh, needle) >= 0
}

fn int_to_str(v: int) -> str { mut b = buf_new(32); buf_int(b, v); return buf_to_str(b) }

fn join_path(a: str, b: str) -> str {
    mut out = buf_new(len(a) + len(b) + 2)
    buf_str(out, a); buf_byte(out, 47); buf_str(out, b)
    return buf_to_str(out)
}

fn dirname(p: str) -> str {
    let n = len(p)
    mut b = u8_buf(n); u8_write_str(b, 0, p)
    mut last = -1
    for i in irange(0, n) { if b[i] == 47 { last = i } }
    if last <= 0 { return "/" }
    return io_string(b, 0, last)
}

fn read_all(path: str) -> Buf {
    let st = io_stat(path, 0)
    assert(st >= 0, str_cat2("stat failed: ", path))
    mut out = buf_new(st + 64)
    if st == 0 { return out }
    let fd = io_open(path, 0)
    assert(fd >= 0, str_cat2("open failed: ", path))
    mut pos = 0
    while pos < st {
        let g = io_read(fd, out.data, pos, st - pos)
        assert(g > 0, "short read")
        pos = pos + g
    }
    io_close(fd)
    out.len = st
    return out
}

fn write_all(path: str, data: u8_buf, n: int) {
    let fd = io_open(path, 5)
    assert(fd >= 0, str_cat2("open write failed: ", path))
    assert(io_truncate(fd, 0) == 0, "trunc failed")
    mut pos = 0
    while pos < n {
        let w = io_write(fd, data, pos, n - pos)
        assert(w > 0, "short write")
        pos = pos + w
    }
    assert(io_close(fd) == 0, "close failed")
    return 0
}

fn run_cap(cmd: Buf, out_p: str, err_p: str) -> int {
    let ofd = io_open(out_p, 5); assert(ofd >= 0, "open out"); assert(io_truncate(ofd, 0) == 0, "trunc out")
    let efd = io_open(err_p, 5); assert(efd >= 0, "open err"); assert(io_truncate(efd, 0) == 0, "trunc err")
    let rc = io_run(cmd.data, cmd.len, ofd, efd)
    io_close(ofd); io_close(efd)
    return rc
}

fn env_cwd(cwd: str) -> Buf {
    mut a = buf_new(512)
    buf_cstr(a, "/usr/bin/env"); buf_cstr(a, "-C"); buf_cstr(a, cwd)
    return a
}

// --- Shared test context ---
struct Env {
    root: str,
    build: str,
    rush: str,
    tmp: str,
    out_p: str,
    err_p: str,
    asm1_p: str,
    asm2_p: str,
    exe_p: str,
    llm_lib: str,
    gfx_lib: str,
    airbug_lib: str
}

fn bundle_pkg(root: str, rush_bin: str, tmp: str, pkg_name: str) -> str {
    let out = join_path(tmp, str_cat2(pkg_name, "_lib.r"))
    if io_stat(out, 0) < 0 {
        mut c = env_cwd(tmp)
        buf_cstr(c, rush_bin); buf_cstr(c, "pkg")
        buf_cstr(c, "--manifest-dir"); buf_cstr(c, join_path(join_path(root, "packages"), pkg_name))
        buf_cstr(c, "--cache-dir"); buf_cstr(c, join_path(tmp, "pkg_cache"))
        buf_cstr(c, "bundle"); buf_cstr(c, "--emit-program"); buf_cstr(c, out)
        assert(run_cap(c, join_path(tmp, "b_out.txt"), join_path(tmp, "b_err.txt")) == 0, str_cat2("bundle failed: ", pkg_name))
    }
    return buf_to_str(read_all(out))
}

fn strip_pkg_uses(src: str) -> str {
    mut b = buf_new(len(src) + 8); buf_str(b, src)
    mut out = buf_new(len(src) + 8)
    mut pos = 0
    while pos < b.len {
        mut eol = u8_find_byte(b.data, pos, b.len, 10)
        if eol < 0 { eol = b.len }
        let ln = io_string(b.data, pos, eol - pos)
        let st = str_trim(ln)
        if str_eq(st, "use math") == 0 && str_eq(st, "use llm") == 0 && str_eq(st, "use gfx") == 0 &&
           str_eq(st, "use gfx2d") == 0 && str_eq(st, "use gfx3d") == 0 && str_eq(st, "use airbug") == 0 {
            buf_str(out, ln); buf_byte(out, 10)
        }
        pos = eol + 1
    }
    return buf_to_str(out)
}

fn with_lib(lib: str, src: str) -> str {
    mut out = buf_new(len(lib) + len(src) + 8)
    buf_str(out, lib); buf_byte(out, 10); buf_str(out, strip_pkg_uses(src))
    return buf_to_str(out)
}

fn build_aot(env: Env, src_p: str, io_flag: int) -> str {
    mut chk = env_cwd(env.tmp)
    buf_cstr(chk, env.rush)
    if io_flag != 0 { buf_cstr(chk, "--io") }
    buf_cstr(chk, "--check"); buf_cstr(chk, src_p)
    assert(run_cap(chk, env.out_p, env.err_p) == 0, str_cat2("--check failed: ", src_p))

    mut em = env_cwd(env.tmp)
    buf_cstr(em, env.rush)
    if io_flag != 0 { buf_cstr(em, "--io") }
    buf_cstr(em, "--emit-asm"); buf_cstr(em, src_p)
    assert(run_cap(em, env.asm1_p, env.err_p) == 0, str_cat2("--emit-asm failed: ", src_p))
    let a1 = read_all(env.asm1_p)
    assert(a1.len >= 5 && u8_eq(a1.data, 0, 5, ".text") != 0, "asm must start with .text")
    assert(run_cap(em, env.asm2_p, env.err_p) == 0, "second --emit-asm failed")
    assert(buf_eq(a1, read_all(env.asm2_p)) != 0, "non-deterministic --emit-asm")

    mut cl = env_cwd(env.tmp)
    buf_cstr(cl, "/usr/bin/clang"); buf_cstr(cl, "-arch"); buf_cstr(cl, "arm64"); buf_cstr(cl, "-Wl,-dead_strip")
    buf_cstr(cl, env.asm1_p); buf_cstr(cl, join_path(env.build, "obj/aot_main.o")); buf_cstr(cl, join_path(env.build, "librush_asm.a"))
    buf_cstr(cl, "-o"); buf_cstr(cl, env.exe_p)
    assert(run_cap(cl, env.out_p, env.err_p) == 0, str_cat2("clang failed: ", src_p))
    return env.exe_p
}

fn compare_file(env: Env, src_p: str, want: str, io_flag: int) {
    let exe = build_aot(env, src_p, io_flag)
    mut cj = env_cwd(env.tmp)
    buf_cstr(cj, env.rush)
    if io_flag != 0 { buf_cstr(cj, "--io") }
    buf_cstr(cj, src_p)
    assert(run_cap(cj, env.out_p, env.err_p) == 0, str_cat2("JIT failed: ", src_p))
    let oj = str_trim_buf(read_all(env.out_p))
    assert(str_eq(oj, want) != 0, str_cat3("JIT mismatch for ", src_p, str_cat2(": ", oj)))

    mut ca = env_cwd(env.tmp)
    buf_cstr(ca, exe)
    assert(run_cap(ca, env.out_p, env.err_p) == 0, str_cat2("AOT failed: ", src_p))
    let oa = str_trim_buf(read_all(env.out_p))
    assert(str_eq(oa, want) != 0, str_cat3("AOT mismatch for ", src_p, str_cat2(": ", oa)))
    return 0
}

fn compare_src(env: Env, name: str, src: str, want: str, io_flag: int) {
    let p = join_path(env.tmp, str_cat2(name, ".r"))
    mut b = buf_new(len(src) + 8); buf_str(b, src)
    write_all(p, b.data, b.len)
    compare_file(env, p, want, io_flag)
    return 0
}

// --- IEEE-754 binary16 helpers (for GGUF Q8_0 / Q4_0) ---
fn f32_to_f16(v: float) -> int {
    let bits = io_bits32(v) & 4294967295
    let sign = (bits >> 16) & 32768
    let exp = (bits >> 23) & 255
    let mant = bits & 8388607
    if exp == 255 {
        if mant != 0 { return sign + 32256 }
        return sign + 31744
    }
    let e = exp - 127 + 15
    if e >= 31 { return sign + 31744 }
    if e <= 0 {
        if e < -10 { return sign }
        let m = (mant + 8388608) >> (14 - e)
        return sign + m
    }
    mut half = sign + (e << 10) + (mant >> 13)
    if (mant & 4096) != 0 { half = half + 1 }
    return half
}

fn f16_to_f32(h: int) -> float {
    let sign = (h & 32768) << 16
    let exp = (h >> 10) & 31
    let mant = h & 1023
    if exp == 0 {
        if mant == 0 { return io_float32(sign) }
        mut e = -14
        mut m = mant
        while (m & 1024) == 0 { m = m << 1; e = e - 1 }
        m = m & 1023
        return io_float32(sign + ((e + 127) << 23) + (m << 13))
    }
    if exp == 31 { return io_float32(sign + 2139095040 + (mant << 13)) }
    return io_float32(sign + ((exp - 15 + 127) << 23) + (mant << 13))
}

fn f32_round(v: float) -> float { return io_float32(io_bits32(v)) }

// --- Pure Rush PNG validator (signature + CRCs + IHDR + stored zlib + Adler-32 + pixels) ---
fn be32(b: u8_buf, off: int) -> int {
    return (b[off] << 24) + (b[off + 1] << 16) + (b[off + 2] << 8) + b[off + 3]
}

fn adler32(b: u8_buf, off: int, n: int) -> int {
    mut a = 1
    mut s = 0
    for i in irange(0, n) {
        a = (a + b[off + i]) % 65521
        s = (s + a) % 65521
    }
    return (s << 16) + a
}

fn check_png(data: Buf, width: int, height: int) {
    assert(data.len > 33, "png too small")
    assert(data.data[0] == 137 && data.data[1] == 80 && data.data[2] == 78 && data.data[3] == 71 &&
           data.data[4] == 13 && data.data[5] == 10 && data.data[6] == 26 && data.data[7] == 10, "bad png signature")
    mut pos = 8
    mut idx = 0
    mut ihdr_off = 0
    mut idat_off = 0
    mut idat_len = 0
    while pos < data.len {
        let n = be32(data.data, pos)
        let crc = be32(data.data, pos + 8 + n)
        assert(u8_crc32(data.data, pos + 4, n + 4, 0) == crc, "png chunk CRC mismatch")
        if idx == 0 {
            assert(u8_eq(data.data, pos + 4, 4, "IHDR") != 0 && n == 13, "expected IHDR")
            ihdr_off = pos + 8
        } else if idx == 1 {
            assert(u8_eq(data.data, pos + 4, 4, "IDAT") != 0, "expected IDAT")
            idat_off = pos + 8
            idat_len = n
        } else if idx == 2 {
            assert(u8_eq(data.data, pos + 4, 4, "IEND") != 0 && n == 0, "expected IEND")
        } else {
            assert(0, "unexpected extra PNG chunk")
        }
        pos = pos + 12 + n
        idx = idx + 1
    }
    assert(pos == data.len && idx == 3, "png chunk count")
    assert(be32(data.data, ihdr_off) == width && be32(data.data, ihdr_off + 4) == height, "IHDR dims")
    assert(data.data[ihdr_off + 8] == 8 && data.data[ihdr_off + 9] == 6 &&
           data.data[ihdr_off + 10] == 0 && data.data[ihdr_off + 11] == 0 && data.data[ihdr_off + 12] == 0, "IHDR format")

    // Stored-block zlib inflate
    assert(idat_len >= 6 && data.data[idat_off] == 120 && data.data[idat_off + 1] == 1, "expected zlib header 78 01")
    let stride = 1 + width * 4
    let expect_len = stride * height
    mut pixels = u8_buf(expect_len)
    mut zp = idat_off + 2
    let zend = idat_off + idat_len - 4
    mut out_p = 0
    mut done = 0
    while done == 0 {
        assert(zp + 5 <= zend, "truncated deflate block")
        let bhdr = data.data[zp]
        done = bhdr & 1
        assert(((bhdr >> 1) & 3) == 0, "expected stored deflate block")
        let blen = data.data[zp + 1] + (data.data[zp + 2] << 8)
        let nlen = data.data[zp + 3] + (data.data[zp + 4] << 8)
        assert((blen + nlen) == 65535, "deflate LEN/NLEN mismatch")
        zp = zp + 5
        assert(zp + blen <= zend && out_p + blen <= expect_len, "deflate overflow")
        buf_copy(pixels, out_p, data.data, zp, blen)
        zp = zp + blen
        out_p = out_p + blen
    }
    assert(zp == zend && out_p == expect_len, "deflate size mismatch")
    assert(adler32(pixels, 0, expect_len) == be32(data.data, zend), "zlib Adler-32 mismatch")

    // Check filter bytes are all 0
    for y in irange(0, height) {
        assert(pixels[y * stride] == 0, "nonzero PNG filter byte")
    }

    if width == 960 {
        mut sum_occ = 0
        mut max_occ = 0
        for y in irange(0, height) {
            let ro = y * stride + 1
            let r0 = pixels[ro]; let g0 = pixels[ro + 1]; let b0 = pixels[ro + 2]; let a0 = pixels[ro + 3]
            assert(a0 == 255, "alpha != 255")
            let re = ro + (width - 1) * 4
            assert(pixels[re] == r0 && pixels[re + 1] == g0 && pixels[re + 2] == b0 && pixels[re + 3] == 255, "border mismatch")
            mut occ = 0
            for x in irange(0, width) {
                let px = ro + x * 4
                assert(pixels[px + 3] == 255, "alpha != 255")
                if pixels[px] != r0 || pixels[px + 1] != g0 || pixels[px + 2] != b0 {
                    occ = occ + 1
                }
            }
            if y < 30 || y >= height - 30 { assert(occ == 0, "mesh border not empty") }
            sum_occ = sum_occ + occ
            if occ > max_occ { max_occ = occ }
        }
        assert(float(sum_occ) > float(width * height) * 0.2, "mesh occupancy too low")
        assert(max_occ > width / 2, "mesh max row occupancy too low")
        return 0
    }

    let br = pixels[1]; let bg = pixels[2]; let bb = pixels[3]; let ba = pixels[4]
    mut bg_cnt = 0
    for y in irange(0, height) {
        let ro = y * stride + 1
        for x in irange(0, width) {
            let px = ro + x * 4
            if pixels[px] == br && pixels[px + 1] == bg && pixels[px + 2] == bb && pixels[px + 3] == ba {
                bg_cnt = bg_cnt + 1
            }
        }
    }
    let total_px = float(width * height)
    assert(float(bg_cnt) < total_px * 0.98 && float(bg_cnt) > total_px * 0.25, "png bg ratio out of range")
    return 0
}

fn test_gfx_example(env: Env, name: str, width: int, height: int) {
    let raw = buf_to_str(read_all(join_path(join_path(env.root, "packages/gfx/examples"), str_cat2(name, ".r"))))
    let src_p = join_path(env.tmp, str_cat2("gfx_ex_", str_cat2(name, ".r")))
    let combined = with_lib(env.gfx_lib, raw)
    mut cb = buf_new(len(combined) + 8); buf_str(cb, combined)
    write_all(src_p, cb.data, cb.len)
    let out_png = join_path(env.tmp, str_cat2(name, ".png"))

    mut chk = env_cwd(env.tmp)
    buf_cstr(chk, env.rush); buf_cstr(chk, "--check"); buf_cstr(chk, "--io"); buf_cstr(chk, src_p)
    buf_cstr(chk, "--"); buf_cstr(chk, out_png)
    assert(run_cap(chk, env.out_p, env.err_p) == 0, str_cat2("gfx check failed: ", name))
    assert(io_stat(out_png, 0) < 0, "check executed file-writing program")

    let exe = build_aot(env, src_p, 1)
    mut cj = env_cwd(env.tmp)
    buf_cstr(cj, env.rush); buf_cstr(cj, "--io"); buf_cstr(cj, src_p); buf_cstr(cj, "--"); buf_cstr(cj, out_png)
    assert(run_cap(cj, env.out_p, env.err_p) == 0 && str_eq(str_trim_buf(read_all(env.out_p)), "1") != 0, "gfx JIT render failed")
    let first = read_all(out_png)
    check_png(first, width, height)

    mut ca = env_cwd(env.tmp)
    buf_cstr(ca, exe); buf_cstr(ca, out_png)
    assert(run_cap(ca, env.out_p, env.err_p) == 0 && str_eq(str_trim_buf(read_all(env.out_p)), "0") != 0, "gfx AOT collision failed")
    assert(buf_eq(first, read_all(out_png)) != 0, "gfx AOT modified existing png")

    assert(io_unlink(out_png) == 0, "unlink png failed")
    assert(run_cap(ca, env.out_p, env.err_p) == 0 && str_eq(str_trim_buf(read_all(env.out_p)), "1") != 0, "gfx AOT recreate failed")
    assert(buf_eq(first, read_all(out_png)) != 0, "gfx AOT png differs from JIT")
    return 0
}

fn test_docs_stdlib(env: Env) {
    let docs = read_all(join_path(env.root, "docs/STDLIB.md"))
    mut pos = 0
    mut found = 0
    while pos < docs.len {
        let start = u8_find(docs.data, pos, docs.len, "```rush")
        if start < 0 { break }
        let nl = u8_find_byte(docs.data, start, docs.len, 10)
        assert(nl >= 0, "bad fence in STDLIB.md")
        let end = u8_find(docs.data, nl + 1, docs.len, "```")
        assert(end > nl, "unclosed fence in STDLIB.md")
        let code = io_string(docs.data, nl + 1, end - (nl + 1))
        mut want = "7"
        if found == 1 { want = "77" }
        if found == 2 { want = "16" }
        compare_src(env, str_cat2("guide_", int_to_str(found)), code, want, 0)
        found = found + 1
        pos = end + 3
    }
    assert(found == 3, "expected exactly 3 fenced rush examples in docs/STDLIB.md")
    return 0
}

fn test_native_math(env: Env) {
    let inc = read_all(join_path(env.root, "src/kernels/math_functions.inc"))
    mut cnt = 0
    mut p = 0
    while p < inc.len {
        let idx = u8_find(inc.data, p, inc.len, "RUSH_MATH ")
        if idx < 0 { break }
        cnt = cnt + 1
        p = idx + 10
    }
    assert(cnt == 26, "expected 26 RUSH_MATH entries")

    mut c = buf_new(2048)
    buf_line(c, "use math")
    buf_line(c, "fn chk(i: int, got: float, want: float) -> int { return if abs(got - want) < 0.000000000001 { 0 } else { i } }")
    buf_line(c, "fn verify() -> int {")
    buf_line(c, "  mut e = 0")
    buf_line(c, "  e = chk(1, sin(0.75), 0.68163876002333412); if e { return e }")
    buf_line(c, "  e = chk(2, cos(0.75), 0.73168886887382090); if e { return e }")
    buf_line(c, "  e = chk(3, tan(0.75), 0.93159645994407236); if e { return e }")
    buf_line(c, "  e = chk(4, asin(0.75), 0.84806207898148100); if e { return e }")
    buf_line(c, "  e = chk(5, acos(0.75), 0.72273424781341566); if e { return e }")
    buf_line(c, "  e = chk(6, atan(0.75), 0.64350110879328437); if e { return e }")
    buf_line(c, "  e = chk(7, atan2(0.75, 2), 0.35877067027057225); if e { return e }")
    buf_line(c, "  e = chk(8, hypot(0.75, 2), 2.13600093632938259); if e { return e }")
    buf_line(c, "  e = chk(9, exp(0.75), 2.11700001661267478); if e { return e }")
    buf_line(c, "  e = chk(10, exp2(0.75), 1.68179283050742900); if e { return e }")
    buf_line(c, "  e = chk(11, expm1(0.75), 1.11700001661267456); if e { return e }")
    buf_line(c, "  e = chk(12, log(0.75), -0.28768207245178090); if e { return e }")
    buf_line(c, "  e = chk(13, log2(0.75), -0.41503749927884381); if e { return e }")
    buf_line(c, "  e = chk(14, log10(0.75), -0.12493873660829995); if e { return e }")
    buf_line(c, "  e = chk(15, log1p(0.75), 0.55961578793542266); if e { return e }")
    buf_line(c, "  e = chk(16, pow(0.75, 2), 0.56250000000000000); if e { return e }")
    buf_line(c, "  e = chk(17, fmod(0.75, 2), 0.75000000000000000); if e { return e }")
    buf_line(c, "  e = chk(18, cbrt(0.75), 0.90856029641606983); if e { return e }")
    buf_line(c, "  e = chk(19, sinh(0.75), 0.82231673193582999); if e { return e }")
    buf_line(c, "  e = chk(20, cosh(0.75), 1.29468328467684479); if e { return e }")
    buf_line(c, "  e = chk(21, tanh(0.75), 0.63514895238728730); if e { return e }")
    buf_line(c, "  e = chk(22, floor(0.75), 0.0); if e { return e }")
    buf_line(c, "  e = chk(23, ceil(0.75), 1.0); if e { return e }")
    buf_line(c, "  e = chk(24, round(0.75), 1.0); if e { return e }")
    buf_line(c, "  e = chk(25, trunc(0.75), 0.0); if e { return e }")
    buf_line(c, "  e = chk(26, erf(0.75), 0.71115563365351520); if e { return e }")
    buf_line(c, "  return 1337")
    buf_line(c, "}")
    buf_line(c, "verify()")
    compare_src(env, "native_math_26", buf_to_str(c), "1337", 0)
    return 0
}

fn reject_both(env: Env, src: str, label: str) {
    for mode_i in irange(0, 2) {
        mut c = env_cwd(env.tmp)
        buf_cstr(c, env.rush)
        if mode_i == 0 { buf_cstr(c, "--check") } else { buf_cstr(c, "--emit-asm") }
        buf_cstr(c, "-e"); buf_cstr(c, src)
        assert(run_cap(c, env.out_p, env.err_p) != 0, str_cat2("expected reject: ", label))
    }
    return 0
}

fn test_bundled_diags(env: Env) {
    reject_both(env, with_lib(env.llm_lib, "softmax(i64_buf(2))"), "llm softmax")
    reject_both(env, with_lib(env.llm_lib, "argmax(0)"), "llm argmax")
    reject_both(env, with_lib(env.llm_lib, "kv_cache(1,2.5,3,4)"), "llm kv_cache")
    reject_both(env, with_lib(env.llm_lib, "kv_push(kv_cache(1,1,1,1),i64_buf(1),f64_buf(1))"), "llm kv_push")
    reject_both(env, with_lib(env.llm_lib, "let kv=kv_cache(4,1,2,2); kv.heads=9"), "llm ro kv")
    reject_both(env, with_lib(env.gfx_lib, "mesh3(i64_buf(3),i64_buf(3))"), "gfx mesh3")
    reject_both(env, with_lib(env.gfx_lib, "transform3(vec2(1,2),quat(0,0,0,1),vec3(1,1,1))"), "gfx transform3")
    reject_both(env, with_lib(env.gfx_lib, "canvas(1.5,2)"), "gfx canvas")
    mut forb = buf_new(64); buf_str(forb, "save_png(canvas(8,8),"); buf_qstr(forb, "forbidden"); buf_str(forb, ")")
    reject_both(env, with_lib(env.gfx_lib, buf_to_str(forb)), "gfx save_png")
    reject_both(env, with_lib(env.gfx_lib, "let c=canvas(4,4); c.width=1"), "gfx ro canvas")
    reject_both(env, with_lib(env.gfx_lib, "let cam=look_at(vec3(0,0,5),vec3(0,0,0),vec3(0,1,0),1.0,0.1,10.0); cam.eye.x=1.0"), "gfx ro cam")
    assert(io_stat(join_path(env.tmp, "forbidden"), 0) < 0, "forbidden file created")
    return 0
}

fn test_cache_and_transformer_oracles(env: Env) {
    // 1. Independent 9-step GQA KV-cache oracle (4 Q heads, 2 KV heads, kdim=3, vdim=2)
    mut c1 = buf_new(4096)
    buf_line(c1, "fn ref_step(kh: f64_buf, vh: f64_buf, t_max: int, q: f64_buf, out: f64_buf) -> int {")
    buf_line(c1, "  for h in irange(0, 4) {")
    buf_line(c1, "    let g = h / 2")
    buf_line(c1, "    mut sc = f64_buf(9)")
    buf_line(c1, "    mut mx = -1000000000000.0")
    buf_line(c1, "    for t in irange(0, t_max) {")
    buf_line(c1, "      mut dot = 0.0")
    buf_line(c1, "      for j in irange(0, 3) { dot = dot + q[h * 3 + j] * kh[t * 6 + g * 3 + j] }")
    buf_line(c1, "      let s = dot / sqrt(3.0)")
    buf_line(c1, "      sc[t] = s")
    buf_line(c1, "      if s > mx { mx = s }")
    buf_line(c1, "    }")
    buf_line(c1, "    mut denom = 0.0")
    buf_line(c1, "    for t in irange(0, t_max) { sc[t] = exp(sc[t] - mx); denom = denom + sc[t] }")
    buf_line(c1, "    for d in irange(0, 2) {")
    buf_line(c1, "      mut acc = 0.0")
    buf_line(c1, "      for t in irange(0, t_max) { acc = acc + sc[t] * vh[t * 4 + g * 2 + d] }")
    buf_line(c1, "      let ref = acc / denom")
    buf_line(c1, "      if !(abs(out[2 * h + d] - ref) < 0.000000000001) { return 0 }")
    buf_line(c1, "    }")
    buf_line(c1, "  }")
    buf_line(c1, "  return 1")
    buf_line(c1, "}")
    buf_line(c1, "fn run_kv_oracle() -> int {")
    buf_line(c1, "  mut st = 2741")
    buf_line(c1, "  mut c = kv_cache(9, 2, 3, 2)")
    buf_line(c1, "  mut kh = f64_buf(54); mut vh = f64_buf(36)")
    buf_line(c1, "  for step in irange(0, 9) {")
    buf_line(c1, "    mut k = f64_buf(6); mut v = f64_buf(4); mut q = f64_buf(12); mut out = f64_buf(8)")
    buf_line(c1, "    for i in irange(0, 6) { st = (st * 1103515245 + 12345) & 2147483647; k[i] = float(st % 4000 - 2000) / 1000.0; kh[step * 6 + i] = k[i] }")
    buf_line(c1, "    for i in irange(0, 4) { st = (st * 1103515245 + 12345) & 2147483647; v[i] = float(st % 8000 - 4000) / 1000.0; vh[step * 4 + i] = v[i] }")
    buf_line(c1, "    for i in irange(0, 12) { st = (st * 1103515245 + 12345) & 2147483647; q[i] = float(st % 10000 - 5000) / 1000.0 }")
    buf_line(c1, "    if step == 6 { q[0] = 10000.0 }")
    buf_line(c1, "    if !kv_step_into(c, q, k, v, out) { return step + 1 }")
    buf_line(c1, "    if !ref_step(kh, vh, step + 1, q, out) { return step + 20 }")
    buf_line(c1, "  }")
    buf_line(c1, "  return 1337")
    buf_line(c1, "}")
    buf_line(c1, "run_kv_oracle()")
    compare_src(env, "independent_attention", with_lib(env.llm_lib, buf_to_str(c1)), "1337", 0)

    // 2. Independent 5-step transformer oracle (RoPE, SwiGLU, RMSNorm, rep penalty, top-k/top-p/min-p sampling)
    mut c2 = buf_new(8192)
    buf_line(c2, "fn ref_rms(x: f64_buf, w: f64_buf, n: int, mut out: f64_buf) -> int {")
    buf_line(c2, "  mut s = 0.0; for i in irange(0, n) { s = s + x[i] * x[i] }")
    buf_line(c2, "  let inv = 1.0 / sqrt(s / float(n) + 0.00001)")
    buf_line(c2, "  for i in irange(0, n) { out[i] = w[i] * x[i] * inv }")
    buf_line(c2, "  return 0")
    buf_line(c2, "}")
    buf_line(c2, "fn ref_mv(m: f64_buf, r: int, cols: int, x: f64_buf, mut out: f64_buf) -> int {")
    buf_line(c2, "  for i in irange(0, r) { mut s = 0.0; for j in irange(0, cols) { s = s + m[i * cols + j] * x[j] }; out[i] = s }")
    buf_line(c2, "  return 0")
    buf_line(c2, "}")
    buf_line(c2, "fn ref_rope(mut x: f64_buf, heads: int, pos: int) -> int {")
    buf_line(c2, "  let ang = float(pos)")
    buf_line(c2, "  let c = cos(ang); let s = sin(ang)")
    buf_line(c2, "  for h in irange(0, heads) { let o = h * 2; let a = x[o]; let b = x[o + 1]; x[o] = a * c - b * s; x[o + 1] = a * s + b * c }")
    buf_line(c2, "  return 0")
    buf_line(c2, "}")
    buf_line(c2, "fn ref_attn(q: f64_buf, rkh: f64_buf, rvh: f64_buf, pos: int, mut ao: f64_buf) -> int {")
    buf_line(c2, "  for h in irange(0, 2) {")
    buf_line(c2, "    mut scs = f64_buf(5); mut mx = -1000000000.0")
    buf_line(c2, "    for t in irange(0, pos + 1) { let s = (q[h*2]*rkh[t*2] + q[h*2+1]*rkh[t*2+1]) / sqrt(2.0); scs[t] = s; if s > mx { mx = s } }")
    buf_line(c2, "    mut dm = 0.0; for t in irange(0, pos + 1) { scs[t] = exp(scs[t] - mx); dm = dm + scs[t] }")
    buf_line(c2, "    for d in irange(0, 2) { mut acc = 0.0; for t in irange(0, pos + 1) { acc = acc + scs[t] * rvh[t*2+d] }; ao[h*2+d] = acc / dm }")
    buf_line(c2, "  }")
    buf_line(c2, "  return 0")
    buf_line(c2, "}")
    buf_line(c2, "fn fill_lcg(mut b: f64_buf, n: int, rs0: int) -> int {")
    buf_line(c2, "  mut rs = rs0")
    buf_line(c2, "  for i in irange(0, n) { rs = (rs * 1103515245 + 12345) & 2147483647; b[i] = float(rs % 1000 - 500) / 1000.0 }")
    buf_line(c2, "  return rs")
    buf_line(c2, "}")
    buf_line(c2, "fn run_tx_oracle() -> int {")
    buf_line(c2, "  mut rs = 9012")
    buf_line(c2, "  mut emb_b = f64_buf(24); mut wq_b = f64_buf(16); mut wk_b = f64_buf(8); mut wv_b = f64_buf(8)")
    buf_line(c2, "  mut wo_b = f64_buf(16); mut wg_b = f64_buf(24); mut wu_b = f64_buf(24); mut wd_b = f64_buf(24); mut lm_b = f64_buf(24)")
    buf_line(c2, "  rs = fill_lcg(emb_b, 24, rs); rs = fill_lcg(wq_b, 16, rs); rs = fill_lcg(wk_b, 8, rs)")
    buf_line(c2, "  rs = fill_lcg(wv_b, 8, rs); rs = fill_lcg(wo_b, 16, rs); rs = fill_lcg(wg_b, 24, rs)")
    buf_line(c2, "  rs = fill_lcg(wu_b, 24, rs); rs = fill_lcg(wd_b, 24, rs); rs = fill_lcg(lm_b, 24, rs)")
    buf_line(c2, "  mut na = f64_buf(4); mut nf = f64_buf(4); mut nfin = f64_buf(4)")
    buf_line(c2, "  for i in irange(0, 4) { na[i] = 0.8 + float(i) * 0.1; nf[i] = 1.2 - float(i) * 0.1; nfin[i] = 0.9 + float(i) * 0.05 }")
    buf_line(c2, "  let emb = matrix(6, 4, emb_b); let lm_head = matrix(6, 4, lm_b)")
    buf_line(c2, "  let w = TransformerWeights { norm_attn: na, wq: matrix(4, 4, wq_b), wk: matrix(2, 4, wk_b), wv: matrix(2, 4, wv_b), wo: matrix(4, 4, wo_b), norm_ffn: nf, w_gate: matrix(6, 4, wg_b), w_up: matrix(6, 4, wu_b), w_down: matrix(4, 6, wd_b) }")
    buf_line(c2, "  mut kv = kv_cache(8, 1, 2, 2); mut sc = transformer_scratch(4, 2, 1, 2, 6)")
    buf_line(c2, "  mut x = f64_buf(4); mut rx = f64_buf(4); mut xb = f64_buf(4); mut nx = f64_buf(4)")
    buf_line(c2, "  mut logits = f64_buf(6); mut rlogits = f64_buf(6); mut rkh = f64_buf(10); mut rvh = f64_buf(10)")
    buf_line(c2, "  mut q = f64_buf(4); mut k = f64_buf(2); mut v = f64_buf(2); mut ao = f64_buf(4); mut pr = f64_buf(4)")
    buf_line(c2, "  mut g = f64_buf(6); mut u = f64_buf(6); mut fh = f64_buf(6); mut dn = f64_buf(4)")
    buf_line(c2, "  mut rng = llm_rng(99); mut hist = i64_buf(5); mut tok = 2")
    buf_line(c2, "  for pos in irange(0, 5) {")
    buf_line(c2, "    hist[pos] = tok")
    buf_line(c2, "    for d in irange(0, 4) { rx[d] = emb.data[tok * 4 + d] }")
    buf_line(c2, "    ref_rms(rx, w.norm_attn, 4, xb); ref_mv(w.wq.data, 4, 4, xb, q); ref_mv(w.wk.data, 2, 4, xb, k); ref_mv(w.wv.data, 2, 4, xb, v)")
    buf_line(c2, "    ref_rope(q, 2, pos); ref_rope(k, 1, pos)")
    buf_line(c2, "    rkh[pos * 2] = k[0]; rkh[pos * 2 + 1] = k[1]; rvh[pos * 2] = v[0]; rvh[pos * 2 + 1] = v[1]")
    buf_line(c2, "    ref_attn(q, rkh, rvh, pos, ao)")
    buf_line(c2, "    ref_mv(w.wo.data, 4, 4, ao, pr); for d in irange(0, 4) { rx[d] = rx[d] + pr[d] }")
    buf_line(c2, "    ref_rms(rx, w.norm_ffn, 4, xb); ref_mv(w.w_gate.data, 6, 4, xb, g); ref_mv(w.w_up.data, 6, 4, xb, u)")
    buf_line(c2, "    for i in irange(0, 6) { fh[i] = (g[i] / (1.0 + exp(0.0 - g[i]))) * u[i] }")
    buf_line(c2, "    ref_mv(w.w_down.data, 4, 6, fh, dn); for d in irange(0, 4) { rx[d] = rx[d] + dn[d] }")
    buf_line(c2, "    ref_rms(rx, nfin, 4, nx); ref_mv(lm_head.data, 6, 4, nx, rlogits)")
    buf_line(c2, "    if !embedding_lookup_into(emb, tok, x) { return pos * 10 + 1 }")
    buf_line(c2, "    if !transformer_layer_into(x, w, kv, sc, pos, 10000.0, 0.00001) { return pos * 10 + 2 }")
    buf_line(c2, "    if !rms_norm_into(x, nfin, 0.00001, nx) { return pos * 10 + 3 }")
    buf_line(c2, "    if !matvec_into(lm_head, nx, logits) { return 99 }")
    buf_line(c2, "    for d in irange(0, 6) { if !(abs(logits[d] - rlogits[d]) < 0.00000000001) { return pos * 10 + 4 } }")
    buf_line(c2, "    mut subh = i64_buf(pos + 1); buf_copy(subh, 0, hist, 0, pos + 1)")
    buf_line(c2, "    if !apply_repetition_penalty_into(logits, subh, 1.2) { return 98 }")
    buf_line(c2, "    tok = sample_token(logits, 0.7, 4, 0.9, 0.05, rng)")
    buf_line(c2, "    if tok < 0 || tok >= 6 { return 97 }")
    buf_line(c2, "  }")
    buf_line(c2, "  return 1337")
    buf_line(c2, "}")
    buf_line(c2, "run_tx_oracle()")
    compare_src(env, "transformer_oracle", with_lib(env.llm_lib, buf_to_str(c2)), "1337", 0)
    return 0
}

fn gguf_str(mut b: Buf, s: str) { buf_le64(b, len(s)); buf_str(b, s); return 0 }
fn gguf_kv_u32(mut b: Buf, k: str, v: int) { gguf_str(b, k); buf_le32(b, 4); buf_le32(b, v); return 0 }
fn gguf_kv_f32(mut b: Buf, k: str, v: float) { gguf_str(b, k); buf_le32(b, 6); buf_f32(b, v); return 0 }
fn gguf_pad32(mut b: Buf) { while (b.len % 32) != 0 { buf_byte(b, 0) }; return 0 }

fn quant_q8(mat: f64_buf, rows: int, cols: int) -> Buf {
    mut out = buf_new(rows * (cols / 32) * 34)
    for r in irange(0, rows) {
        mut blk = 0
        while blk < cols {
            mut amax = 0.0
            for j in irange(0, 32) {
                let v = abs(mat[r * cols + blk + j])
                if v > amax { amax = v }
            }
            mut scale = 0.0
            if amax > 0.0 { scale = amax / 127.0 }
            let hb = f32_to_f16(scale)
            buf_le16(out, hb)
            let d = f16_to_f32(hb)
            for j in irange(0, 32) {
                mut q = 0
                if d != 0.0 {
                    q = int(round(mat[r * cols + blk + j] / d))
                    if q < -127 { q = -127 }
                    if q > 127 { q = 127 }
                }
                buf_byte(out, q & 255)
            }
            blk = blk + 32
        }
    }
    return out
}

fn quant_q4(mat: f64_buf, rows: int, cols: int) -> Buf {
    mut out = buf_new(rows * (cols / 32) * 18)
    for r in irange(0, rows) {
        mut blk = 0
        while blk < cols {
            mut amax = 0.0
            for j in irange(0, 32) {
                let v = abs(mat[r * cols + blk + j])
                if v > amax { amax = v }
            }
            mut scale = 0.0
            if amax > 0.0 { scale = amax / 7.0 }
            let hb = f32_to_f16(scale)
            buf_le16(out, hb)
            let d = f16_to_f32(hb)
            mut qs = i64_buf(32)
            for j in irange(0, 32) {
                mut q = 0
                if d != 0.0 {
                    q = int(round(mat[r * cols + blk + j] / d))
                    if q < -8 { q = -8 }
                    if q > 7 { q = 7 }
                }
                qs[j] = q + 8
            }
            for j in irange(0, 16) {
                buf_byte(out, ((qs[j + 16] << 4) + qs[j]) & 255)
            }
            blk = blk + 32
        }
    }
    return out
}

fn gguf_pack_f32(mat: f64_buf, n: int) -> Buf {
    mut out = buf_new(n * 4)
    for i in irange(0, n) { buf_f32(out, mat[i]) }
    return out
}

fn gguf_add_t1(mut hdr: Buf, mut blob: Buf, name: str, d0: int, tt: int, pay: Buf) {
    gguf_str(hdr, name); buf_le32(hdr, 1); buf_le64(hdr, d0); buf_le32(hdr, tt); buf_le64(hdr, blob.len)
    buf_slice(blob, pay.data, 0, pay.len); gguf_pad32(blob)
    return 0
}

fn gguf_add_t2(mut hdr: Buf, mut blob: Buf, name: str, d0: int, d1: int, tt: int, pay: Buf) {
    gguf_str(hdr, name); buf_le32(hdr, 2); buf_le64(hdr, d0); buf_le64(hdr, d1); buf_le32(hdr, tt); buf_le64(hdr, blob.len)
    buf_slice(blob, pay.data, 0, pay.len); gguf_pad32(blob)
    return 0
}

fn test_gguf_oracle(env: Env) {
    // 32-dim GGUF v3 exercising F32 + Q8_0 + Q4_0 + io_mmap + transformer_layer_f32_into
    let dim = 32; let nh = 4; let nkv = 2; let hd = 8; let hid = 64
    let qd = 32; let kvd = 16; let vocab = 8
    mut na = f64_buf(dim); mut nf = f64_buf(dim); mut xin = f64_buf(dim)
    for i in irange(0, dim) {
        na[i] = f32_round(0.9 + 0.1 * cos(float(i + 1) * 0.21))
        nf[i] = f32_round(0.9 + 0.1 * cos(float(i + 2) * 0.21))
        xin[i] = f32_round(sin(float(i + 5) * 0.37) * 0.5)
    }
    mut wq = f64_buf(qd * dim); mut wo = f64_buf(dim * qd)
    mut wk = f64_buf(kvd * dim); mut wv = f64_buf(kvd * dim)
    mut wg = f64_buf(hid * dim); mut wu = f64_buf(hid * dim); mut wd = f64_buf(dim * hid)
    for i in irange(0, qd * dim) { wq[i] = f32_round(sin(float(i + 3) * 0.13) * 0.25) }
    for i in irange(0, kvd * dim) { wk[i] = f32_round(sin(float(i + 7) * 0.13) * 0.25) }
    for i in irange(0, kvd * dim) { wv[i] = f32_round(sin(float(i + 11) * 0.13) * 0.25) }
    for i in irange(0, dim * qd) { wo[i] = f32_round(sin(float(i + 13) * 0.13) * 0.25) }
    for i in irange(0, hid * dim) { wg[i] = f32_round(sin(float(i + 17) * 0.13) * 0.25) }
    for i in irange(0, hid * dim) { wu[i] = f32_round(sin(float(i + 19) * 0.13) * 0.25) }
    for i in irange(0, dim * hid) { wd[i] = f32_round(sin(float(i + 23) * 0.13) * 0.25) }

    mut hdr = buf_new(4096)
    buf_str(hdr, "GGUF"); buf_le32(hdr, 3); buf_le64(hdr, 10); buf_le64(hdr, 11)
    gguf_str(hdr, "general.architecture"); buf_le32(hdr, 8); gguf_str(hdr, "llama")
    gguf_kv_u32(hdr, "general.alignment", 32)
    gguf_kv_u32(hdr, "llama.block_count", 1)
    gguf_kv_u32(hdr, "llama.embedding_length", dim)
    gguf_kv_u32(hdr, "llama.attention.head_count", nh)
    gguf_kv_u32(hdr, "llama.attention.head_count_kv", nkv)
    gguf_kv_u32(hdr, "llama.feed_forward_length", hid)
    gguf_kv_u32(hdr, "llama.context_length", 16)
    gguf_kv_u32(hdr, "llama.vocab_size", vocab)
    gguf_kv_f32(hdr, "llama.rope.freq_base", 10000.0)
    gguf_kv_f32(hdr, "llama.attention.layer_norm_rms_epsilon", 0.00001)

    mut blob = buf_new(65536)
    gguf_add_t1(hdr, blob, "blk.0.attn_norm.weight", dim, 0, gguf_pack_f32(na, dim))
    gguf_add_t1(hdr, blob, "blk.0.ffn_norm.weight", dim, 0, gguf_pack_f32(nf, dim))
    gguf_add_t2(hdr, blob, "blk.0.attn_q.weight", dim, qd, 0, gguf_pack_f32(wq, qd * dim))
    gguf_add_t2(hdr, blob, "blk.0.attn_k.weight", dim, kvd, 8, quant_q8(wk, kvd, dim))
    gguf_add_t2(hdr, blob, "blk.0.attn_v.weight", dim, kvd, 2, quant_q4(wv, kvd, dim))
    gguf_add_t2(hdr, blob, "blk.0.attn_output.weight", qd, dim, 0, gguf_pack_f32(wo, dim * qd))
    gguf_add_t2(hdr, blob, "blk.0.ffn_gate.weight", dim, hid, 8, quant_q8(wg, hid, dim))
    gguf_add_t2(hdr, blob, "blk.0.ffn_up.weight", dim, hid, 2, quant_q4(wu, hid, dim))
    gguf_add_t2(hdr, blob, "blk.0.ffn_down.weight", hid, dim, 0, gguf_pack_f32(wd, dim * hid))
    gguf_add_t1(hdr, blob, "test.input", dim, 0, gguf_pack_f32(xin, dim))
    gguf_pad32(hdr)

    let gguf_p = join_path(env.tmp, "mini.gguf")
    buf_slice(hdr, blob.data, 0, blob.len)
    write_all(gguf_p, hdr.data, hdr.len)

    mut code = buf_new(4096)
    buf_line(code, "fn run_gguf_oracle() -> int {")
    buf_str(code, "  let mapped = io_mmap("); buf_qstr(code, gguf_p); buf_line(code, ")")
    buf_line(code, "  if len(mapped) < 24 { return 1 }")
    buf_line(code, "  let g = gguf_parse(mapped)")
    buf_line(code, "  if !g.valid || g.version != 3 { return 2 }")
    buf_line(code, "  let cfg = gguf_config(g)")
    buf_line(code, "  if !cfg.valid || cfg.block_count != 1 || cfg.embedding_length != 32 || cfg.head_count != 4 || cfg.head_count_kv != 2 || cfg.feed_forward_length != 64 || cfg.vocab_size != 8 { return 3 }")
    buf_line(code, "  if abs(cfg.rope_freq_base - 10000.0) > 0.001 || abs(cfg.rms_eps - 0.00001) > 0.000001 { return 4 }")
    buf_line(code, "  let tw = TransformerWeightsF32 {")
    buf_line(code, "    dim: cfg.embedding_length, n_heads: cfg.head_count, n_kv_heads: cfg.head_count_kv,")
    buf_line(code, "    head_dim: cfg.embedding_length / cfg.head_count, hidden_dim: cfg.feed_forward_length,")
    buf_str(code, "    norm_attn: gguf_tensor_f32(g, gguf_find_tensor(g, "); buf_qstr(code, "blk.0.attn_norm.weight"); buf_line(code, ")),")
    buf_str(code, "    norm_ffn: gguf_tensor_f32(g, gguf_find_tensor(g, "); buf_qstr(code, "blk.0.ffn_norm.weight"); buf_line(code, ")),")
    buf_str(code, "    wq: qw_f32(gguf_tensor_f32(g, gguf_find_tensor(g, "); buf_qstr(code, "blk.0.attn_q.weight"); buf_line(code, ")), 32, 32),")
    buf_str(code, "    wk: qw_q8_0(gguf_tensor_bytes(g, gguf_find_tensor(g, "); buf_qstr(code, "blk.0.attn_k.weight"); buf_line(code, ")), 16, 32),")
    buf_str(code, "    wv: qw_q4_0(gguf_tensor_bytes(g, gguf_find_tensor(g, "); buf_qstr(code, "blk.0.attn_v.weight"); buf_line(code, ")), 16, 32),")
    buf_str(code, "    wo: qw_f32(gguf_tensor_f32(g, gguf_find_tensor(g, "); buf_qstr(code, "blk.0.attn_output.weight"); buf_line(code, ")), 32, 32),")
    buf_str(code, "    w_gate: qw_q8_0(gguf_tensor_bytes(g, gguf_find_tensor(g, "); buf_qstr(code, "blk.0.ffn_gate.weight"); buf_line(code, ")), 64, 32),")
    buf_str(code, "    w_up: qw_q4_0(gguf_tensor_bytes(g, gguf_find_tensor(g, "); buf_qstr(code, "blk.0.ffn_up.weight"); buf_line(code, ")), 64, 32),")
    buf_str(code, "    w_down: qw_f32(gguf_tensor_f32(g, gguf_find_tensor(g, "); buf_qstr(code, "blk.0.ffn_down.weight"); buf_line(code, ")), 32, 64),")
    buf_line(code, "  }")
    buf_str(code, "  let xin = gguf_tensor_f32(g, gguf_find_tensor(g, "); buf_qstr(code, "test.input"); buf_line(code, "))")
    buf_line(code, "  mut x = f32_buf(32); buf_copy(x, 0, xin, 0, 32)")
    buf_line(code, "  mut kv = kv_f32_cache(8, cfg.head_count_kv, tw.head_dim)")
    buf_line(code, "  mut sc = transformer_scratch_f32(tw.dim, tw.n_heads, tw.n_kv_heads, tw.head_dim, tw.hidden_dim)")
    buf_line(code, "  if !transformer_layer_f32_into(x, tw, kv, sc, 0, cfg.rope_freq_base, cfg.rms_eps) { return 5 }")
    buf_line(code, "  if !transformer_layer_f32_into(x, tw, kv, sc, 1, cfg.rope_freq_base, cfg.rms_eps) { return 6 }")
    buf_line(code, "  for i in irange(0, 32) { if !finite(float(x[i])) { return 100 + i } }")
    buf_line(code, "  mut rng = llm_rng(42)")
    buf_line(code, "  let t0 = f32_sample_token(x, 0.0, 0, 1.0, 0.0, rng)")
    buf_line(code, "  let t1 = f32_sample_token(x, 0.8, 4, 0.9, 0.05, rng)")
    buf_line(code, "  if t0 != f32_argmax(x) || t1 < 0 || t1 >= len(x) { return 7 }")
    buf_line(code, "  kv_f32_reset(kv)")
    buf_line(code, "  if kv.used != 0 { return 8 }")
    buf_line(code, "  return 1337")
    buf_line(code, "}")
    buf_line(code, "run_gguf_oracle()")
    compare_src(env, "gguf_oracle", with_lib(env.llm_lib, buf_to_str(code)), "1337", 1)
    return 0
}

// --- Airbug loopback HTTP mock server ---
struct MockState {
    srv: int,
    count: atomic_i64,
    bad: atomic_i64
}

fn ab_mock_serve(st: MockState) -> int {
    mut want_body = buf_new(64)
    buf_str(want_body, "@@AIRBUG|LOG|s|t|INFO|1|hello"); buf_byte(want_body, 10)
    mut resp = buf_new(128)
    buf_str(resp, "HTTP/1.1 200 OK"); buf_byte(resp, 13); buf_byte(resp, 10)
    buf_str(resp, "Content-Type: application/json"); buf_byte(resp, 13); buf_byte(resp, 10)
    buf_str(resp, "Content-Length: 24"); buf_byte(resp, 13); buf_byte(resp, 10)
    buf_str(resp, "Connection: close"); buf_byte(resp, 13); buf_byte(resp, 10)
    buf_byte(resp, 13); buf_byte(resp, 10)
    buf_byte(resp, 123); buf_qstr(resp, "ok"); buf_str(resp, ":true,"); buf_qstr(resp, "ingested"); buf_str(resp, ":1"); buf_byte(resp, 125)

    for _i in irange(0, 2) {
        let c = io_net_accept(st.srv, 10000)
        if c < 0 { st.bad.add(1); return -1 }
        mut req = u8_buf(4096)
        mut got = 0
        mut ok_hdr = 0
        while got < 4096 {
            let r = io_net_read(c, req, got, 4096 - got, 3000)
            if r <= 0 { break }
            got = got + r
            mut sep = buf_new(8); buf_byte(sep, 13); buf_byte(sep, 10); buf_byte(sep, 13); buf_byte(sep, 10)
            let hp = u8_find(req, 0, got, buf_to_str(sep))
            if hp >= 0 && got >= hp + 4 + want_body.len {
                ok_hdr = 1
                break
            }
        }
        if ok_hdr == 0 || u8_find(req, 0, got, "POST /api/v1/ingest/airbug") < 0 ||
           u8_find(req, 0, got, buf_to_str(want_body)) < 0 {
            st.bad.add(1)
        }
        io_net_write(c, resp.data, 0, resp.len, 3000)
        io_close(c)
        st.count.add(1)
    }
    return 0
}

fn test_airbug_hub_sdk(env: Env) {
    let srv = io_listen("127.0.0.1", 0, 8)
    assert(srv >= 0, "airbug mock listen failed")
    let port = io_socket(srv, 1)
    let st = MockState { srv: srv, count: atomic_i64(0), bad: atomic_i64(0) }
    let task = spawn ab_mock_serve(st)

    let hub_url = str_cat2("http://127.0.0.1:", int_to_str(port))
    mut code = buf_new(2048)
    buf_line(code, "fn eq_str(a: str, b: str) -> int {")
    buf_line(code, "  if len(a) != len(b) { return 0 }")
    buf_line(code, "  if len(a) == 0 { return 1 }")
    buf_line(code, "  mut ba = u8_buf(len(a)); u8_write_str(ba, 0, a); return u8_eq(ba, 0, len(a), b)")
    buf_line(code, "}")
    buf_line(code, "fn run_ab() -> int {")
    buf_str(code, "mut s = ab_suite("); buf_qstr(code, "hub_sdk"); buf_line(code, ")")
    buf_str(code, "let root = ab_span_start(s, "); buf_qstr(code, "root_op"); buf_line(code, ")")
    buf_str(code, "let child = ab_span_child(s, root, "); buf_qstr(code, "child_op"); buf_line(code, ")")
    buf_line(code, "let tp_root = ab_traceparent(root)")
    buf_line(code, "let tp = ab_traceparent(child)")
    buf_line(code, "if len(tp_root) != 55 || len(tp) != 55 { return 101 }")
    buf_line(code, "mut broot = u8_buf(64); mut btp = u8_buf(64); u8_write_str(broot, 0, tp_root); u8_write_str(btp, 0, tp)")
    buf_str(code, "if u8_eq(btp, 0, 3, "); buf_qstr(code, "00-"); buf_str(code, ") == 0 || btp[35] != 45 || u8_eq(btp, 52, 3, "); buf_qstr(code, "-01"); buf_line(code, ") == 0 { return 102 }")
    buf_line(code, "for i in irange(3, 35) { if broot[i] != btp[i] { return 103 } }")
    buf_line(code, "mut diff = 0; for i in irange(36, 52) { if broot[i] != btp[i] { diff = 1 } }")
    buf_line(code, "if diff == 0 { return 104 }")
    buf_line(code, "ab_span_end(s, child, 1); ab_span_end(s, root, 1)")
    buf_str(code, "if eq_str(ab_hub_url(), "); buf_qstr(code, hub_url); buf_line(code, ") == 0 { return 107 }")
    buf_str(code, "if eq_str(ab_service_url("); buf_qstr(code, "api"); buf_str(code, "), "); buf_qstr(code, "http://127.0.0.1:3001"); buf_line(code, ") == 0 { return 108 }")
    buf_str(code, "if eq_str(ab_service_url("); buf_qstr(code, "cache"); buf_str(code, "), "); buf_qstr(code, "127.0.0.1:6379"); buf_line(code, ") == 0 { return 109 }")
    buf_str(code, "if eq_str(ab_conn_str("); buf_qstr(code, "db"); buf_str(code, "), "); buf_qstr(code, "postgres://local/db"); buf_line(code, ") == 0 { return 110 }")
    buf_str(code, "if eq_str(ab_conn_str("); buf_qstr(code, "LegacyDb"); buf_str(code, "), "); buf_qstr(code, "sqlite://legacy.db"); buf_line(code, ") == 0 { return 111 }")
    buf_str(code, "if ab_hub_push_line("); buf_qstr(code, "127.0.0.1"); buf_str(code, ", "); buf_int(code, port); buf_str(code, ", "); buf_qstr(code, "@@AIRBUG|LOG|s|t|INFO|1|hello"); buf_line(code, ") != 1 { return 112 }")
    buf_line(code, "return 1337")
    buf_line(code, "}")
    buf_line(code, "run_ab()")

    let src_p = join_path(env.tmp, "airbug_hub_sdk.r")
    let full = with_lib(env.airbug_lib, buf_to_str(code))
    mut fb = buf_new(len(full) + 8); buf_str(fb, full)
    write_all(src_p, fb.data, fb.len)

    mut cj = env_cwd(env.tmp)
    buf_cstr(cj, str_cat2("RUSH_HUB_URL=", hub_url))
    buf_cstr(cj, "AIRBUG_HUB=http://127.0.0.1:9")
    buf_cstr(cj, "SERVICES__API__HTTP=http://127.0.0.1:3001")
    buf_cstr(cj, "SERVICES__CACHE__TCP=127.0.0.1:6379")
    buf_cstr(cj, "CONNECTIONSTRINGS__DB=postgres://local/db")
    buf_cstr(cj, "ConnectionStrings__LegacyDb=sqlite://legacy.db")
    buf_cstr(cj, env.rush); buf_cstr(cj, "--io"); buf_cstr(cj, src_p)
    assert(run_cap(cj, env.out_p, env.err_p) == 0, "airbug JIT failed")
    let out_j = buf_to_str(read_all(env.out_p))
    assert(str_contains(out_j, "@@AIRBUG|SPAN|hub_sdk|") != 0 && str_contains(out_j, "|child_op|") != 0 && str_contains(out_j, "1337") != 0, "airbug JIT output")

    let exe = build_aot(env, src_p, 1)
    mut ca = env_cwd(env.tmp)
    buf_cstr(ca, str_cat2("RUSH_HUB_URL=", hub_url))
    buf_cstr(ca, "AIRBUG_HUB=http://127.0.0.1:9")
    buf_cstr(ca, "SERVICES__API__HTTP=http://127.0.0.1:3001")
    buf_cstr(ca, "SERVICES__CACHE__TCP=127.0.0.1:6379")
    buf_cstr(ca, "CONNECTIONSTRINGS__DB=postgres://local/db")
    buf_cstr(ca, "ConnectionStrings__LegacyDb=sqlite://legacy.db")
    buf_cstr(ca, exe)
    assert(run_cap(ca, env.out_p, env.err_p) == 0, "airbug AOT failed")
    let out_a = buf_to_str(read_all(env.out_p))
    assert(str_contains(out_a, "@@AIRBUG|SPAN|hub_sdk|") != 0 && str_contains(out_a, "|child_op|") != 0 && str_contains(out_a, "1337") != 0, "airbug AOT output")

    await task
    io_close(srv)
    assert(st.count.load() == 2 && st.bad.load() == 0, "airbug mock POST validation failed")

    // AIRBUG_HUB fallback test
    let fb_p = join_path(env.tmp, "airbug_hub_fallback.r")
    mut fbc = buf_new(256)
    buf_line(fbc, "fn run_fb() -> int {")
    buf_line(fbc, "  mut b = u8_buf(64); let u = ab_hub_url(); if len(u) != 21 { return 1 }")
    buf_str(fbc, "  u8_write_str(b, 0, u); if u8_eq(b, 0, 21, "); buf_qstr(fbc, "http://127.0.0.1:7777"); buf_line(fbc, ") == 0 { return 2 }")
    buf_line(fbc, "  return 1337")
    buf_line(fbc, "}")
    buf_line(fbc, "run_fb()")
    let fbs = with_lib(env.airbug_lib, buf_to_str(fbc))
    mut fbb = buf_new(len(fbs) + 8); buf_str(fbb, fbs)
    write_all(fb_p, fbb.data, fbb.len)
    mut cfb = env_cwd(env.tmp)
    buf_cstr(cfb, "-u"); buf_cstr(cfb, "RUSH_HUB_URL")
    buf_cstr(cfb, "AIRBUG_HUB=http://127.0.0.1:7777")
    buf_cstr(cfb, env.rush); buf_cstr(cfb, "--io"); buf_cstr(cfb, fb_p)
    assert(run_cap(cfb, env.out_p, env.err_p) == 0 && str_eq(str_trim_buf(read_all(env.out_p)), "1337") != 0, "airbug fallback failed")
    return 0
}

// --- Entry ---
mut build_arg = "build"
if io_argc() >= 1 { build_arg = io_arg(0) }
let src_real = io_realpath(io_source())
let root = dirname(dirname(dirname(src_real)))
let build = io_realpath(build_arg)
let rush = join_path(build, "rush")

mut tmp_b = buf_new(128)
buf_str(tmp_b, "/tmp/rush_std_"); buf_int(tmp_b, io_now_ms()); buf_byte(tmp_b, 95); buf_int(tmp_b, io_serial())
let tmp = buf_to_str(tmp_b)
assert(io_mkdir(tmp) == 0, "mkdir tmp failed")

let env = Env {
    root: root,
    build: build,
    rush: rush,
    tmp: tmp,
    out_p: join_path(tmp, "out.txt"),
    err_p: join_path(tmp, "err.txt"),
    asm1_p: join_path(tmp, "asm1.s"),
    asm2_p: join_path(tmp, "asm2.s"),
    exe_p: join_path(tmp, "app.out"),
    llm_lib: bundle_pkg(root, rush, tmp, "llm"),
    gfx_lib: bundle_pkg(root, rush, tmp, "gfx"),
    airbug_lib: bundle_pkg(root, rush, tmp, "airbug")
}

compare_file(env, join_path(root, "tests/rush/std_checks.r"), "1337", 0)
compare_file(env, join_path(root, "tests/rush/structures.r"), "1337", 0)
compare_src(env, "llm_ex_kv", with_lib(env.llm_lib, buf_to_str(read_all(join_path(root, "packages/llm/examples/kv.r")))), "7.386351", 0)
compare_src(env, "llm_ex_attention", with_lib(env.llm_lib, buf_to_str(read_all(join_path(root, "packages/llm/examples/attention.r")))), "1", 0)
compare_src(env, "llm_ex_transformer", with_lib(env.llm_lib, buf_to_str(read_all(join_path(root, "packages/llm/examples/transformer.r")))), "55", 0)
compare_file(env, join_path(root, "examples/math.r"), "6.324555", 0)

mut nl_b = buf_new(4); buf_byte(nl_b, 10); let nl_s = buf_to_str(nl_b)
compare_src(env, "res0", str_cat3("use math", nl_s, "vec2(1.25, 2)"), "vec2(1.25, 2)", 0)
compare_src(env, "res1", str_cat3("use math", nl_s, "vec3(2,3,6)*2+vec3(1,2,3)"), "vec3(5, 8, 15)", 0)
compare_src(env, "res2", str_cat3("use math", nl_s, "let v= -vec4(1,2,3,4); v"), "vec4(-1, -2, -3, -4)", 0)
compare_src(env, "res3", str_cat3("use math", nl_s, "fn f(x:int) -> float {if x {return 1};return 2.5};f(1)+f(0)"), "3.5", 0)
compare_src(env, "res4", str_cat3("use math", nl_s, "fn f(x:int) -> float {x}; f(3)*0.5"), "1.5", 0)

test_docs_stdlib(env)
test_native_math(env)
test_bundled_diags(env)
test_cache_and_transformer_oracles(env)
test_gguf_oracle(env)
test_airbug_hub_sdk(env)
test_gfx_example(env, "mesh", 960, 640)
test_gfx_example(env, "wave", 900, 600)
test_gfx_example(env, "orbits", 760, 520)

mut rm_cmd = buf_new(256)
buf_cstr(rm_cmd, "/bin/rm"); buf_cstr(rm_cmd, "-rf"); buf_cstr(rm_cmd, tmp)
io_run(rm_cmd.data, rm_cmd.len, -1, -1)

mut ok = buf_new(160)
buf_line(ok, "Standard modules, 26 math functions, tensors, KV/transformer/GGUF oracles, Airbug SDK and 3 JIT/AOT PNGs passed (pure Rush)")
io_write(1, ok.data, 0, ok.len)
0
