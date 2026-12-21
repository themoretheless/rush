// Pure Rush replacement for the stateful, crypto, AEAD, gzip, file, env,
// source, and mmap checks in tests/py/test_io.py.
//
// Usage:
//   build/rush --io tests/rush/test_io.r -- <rush_bin>

struct Buf { data: u8_buf, len: int, cap: int }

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

fn buf_int(mut b: Buf, val0: int) {
    if val0 == 0 { buf_byte(b, 48); return 0 }
    mut v = val0
    if v < 0 { buf_byte(b, 45); v = 0 - v }
    mut tmp = u8_buf(32); mut k = 0
    while v > 0 { tmp[k] = 48 + (v % 10); v = v / 10; k = k + 1 }
    while k > 0 { k = k - 1; buf_byte(b, tmp[k]) }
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
    mut ba = u8_buf(n); u8_write_str(ba, 0, a)
    return u8_eq(ba, 0, n, b)
}

fn str_cat2(a: str, b: str) -> str {
    mut out = buf_new(len(a) + len(b) + 1); buf_str(out, a); buf_str(out, b); return buf_to_str(out)
}

fn str_trim_buf(b: Buf) -> str {
    mut lo = 0
    while lo < b.len && (b.data[lo] == 32 || b.data[lo] == 9 || b.data[lo] == 10 || b.data[lo] == 13) { lo = lo + 1 }
    mut hi = b.len
    while hi > lo && (b.data[hi - 1] == 32 || b.data[hi - 1] == 9 || b.data[hi - 1] == 10 || b.data[hi - 1] == 13) { hi = hi - 1 }
    if hi <= lo { return "" }
    return io_string(b.data, lo, hi - lo)
}

fn join_path(a: str, b: str) -> str {
    mut out = buf_new(len(a) + len(b) + 2)
    buf_str(out, a); buf_byte(out, 47); buf_str(out, b)
    return buf_to_str(out)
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

fn hex_val(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return ch - 48 }
    if ch >= 97 && ch <= 102 { return ch - 87 }
    if ch >= 65 && ch <= 70 { return ch - 55 }
    assert(0, "bad hex char")
    return 0
}

fn hex_to_buf(hex: str) -> Buf {
    let n = len(hex)
    assert((n % 2) == 0, "odd hex len")
    mut hb = u8_buf(n); u8_write_str(hb, 0, hex)
    let out_len = n / 2
    mut out = u8_buf(out_len)
    for i in irange(0, out_len) {
        out[i] = (hex_val(hb[i * 2]) << 4) + hex_val(hb[i * 2 + 1])
    }
    return Buf { data: out, len: out_len, cap: out_len }
}

fn run_eval_expect(rush: str, out_p: str, err_p: str, expr: str, want: str) {
    mut cmd = buf_new(len(expr) + 128)
    buf_cstr(cmd, rush); buf_cstr(cmd, "--io"); buf_cstr(cmd, "-e"); buf_cstr(cmd, expr)
    let ofd = io_open(out_p, 5); assert(io_truncate(ofd, 0) == 0, "trunc")
    let efd = io_open(err_p, 5); assert(io_truncate(efd, 0) == 0, "trunc")
    let rc = io_run(cmd.data, cmd.len, ofd, efd)
    io_close(ofd); io_close(efd)
    let got = str_trim_buf(read_all(out_p))
    assert(rc == 0 && str_eq(got, want) != 0, str_cat2("eval failed, got=", got))
    return 0
}

fn test_sha_hmac() {
    mut key = u8_buf(3); u8_write_str(key, 0, "key")
    mut b = u8_buf(1100)
    mut out = u8_buf(32)
    mut hex_s = ""
    mut hex_h = ""

    // ""
    assert(io_sha256(b, 0, 0, out) == 0, "sha empty")
    hex_s = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    assert(io_compare(out, 0, hex_to_buf(hex_s).data, 0, 32) == 0, "sha empty mismatch")
    assert(io_hmac256(key, 3, b, 0, out) == 0, "hmac empty")
    hex_h = "5d5d139563c95b5967b9bd9a8c9b233a9dedb45072794cd232dc1b74832607d0"
    assert(io_compare(out, 0, hex_to_buf(hex_h).data, 0, 32) == 0, "hmac empty mismatch")

    // "abc"
    u8_write_str(b, 0, "abc")
    assert(io_sha256(b, 0, 3, out) == 0, "sha abc")
    hex_s = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    assert(io_compare(out, 0, hex_to_buf(hex_s).data, 0, 32) == 0, "sha abc mismatch")
    assert(io_hmac256(key, 3, b, 3, out) == 0, "hmac abc")
    hex_h = "9c196e32dc0175f86f4b1cb89289d6619de6bee699e4c378e68309ed97a1a6ab"
    assert(io_compare(out, 0, hex_to_buf(hex_h).data, 0, 32) == 0, "hmac abc mismatch")

    // "A" * 1025
    for i in irange(0, 1025) { b[i] = 65 }
    assert(io_sha256(b, 0, 1025, out) == 0, "sha 1025")
    hex_s = "3e86eb785ddb8469dd20dcc36d5b82a8f3026f18962c1db3ce65f5cdec227bda"
    assert(io_compare(out, 0, hex_to_buf(hex_s).data, 0, 32) == 0, "sha 1025 mismatch")
    assert(io_hmac256(key, 3, b, 1025, out) == 0, "hmac 1025")
    hex_h = "32169c1baefd2e246c23b0d304cd35f0852d83c078e219cacc61842a02879f96"
    assert(io_compare(out, 0, hex_to_buf(hex_h).data, 0, 32) == 0, "hmac 1025 mismatch")
    return 0
}

fn test_aead_and_gzip() {
    mut k = u8_buf(32)
    for i in irange(0, 32) { k[i] = 128 + i }
    let iv_b = hex_to_buf("070000004041424344454647")
    let aad_b = hex_to_buf("50515253c0c1c2c3c4c5c6c7")
    mut pt_raw = u8_buf(115)
    pt_raw[0] = 33 // '!'
    u8_write_str(pt_raw, 1, "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.")
    mut pt_b = Buf { data: pt_raw, len: 115, cap: 115 }
    let ct_want = hex_to_buf(
        "d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee" +
        "62d63dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b6" +
        "7ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585" +
        "808b4831d7bc3ff4def08e4b7a9de576d26586cec64b6116" +
        "1ae10b594f09e26a7e902ecbd0600691")

    mut enc = u8_buf(130)
    mut dec = u8_buf(114)
    let n = io_aead(0, k, iv_b.data, aad_b.data, pt_b.data, 1, 114, enc)
    if n != -2 {
        assert(n == 130, "aead enc len")
        assert(io_compare(enc, 0, ct_want.data, 0, 130) == 0, "aead ct mismatch")
        assert(io_aead(1, k, iv_b.data, aad_b.data, enc, 0, 130, dec) == 114, "aead dec len")
        assert(io_compare(dec, 0, pt_b.data, 1, 114) == 0, "aead pt mismatch")
        enc[129] = enc[129] + 1
        assert(io_aead(1, k, iv_b.data, aad_b.data, enc, 0, 130, dec) == -5, "aead tamper")
        let z = u8_buf(0)
        let t = io_aead(0, k, iv_b.data, z, z, 0, 0, enc)
        assert(t == 16 && io_aead(1, k, iv_b.data, z, enc, 0, t, u8_buf(0)) == 0, "aead zero len")
    }
    assert(io_aead(1, k, iv_b.data, aad_b.data, pt_b.data, 0, 15, dec) == -22, "aead bad1")
    assert(io_aead(0, k, k, aad_b.data, pt_b.data, 0, 0, enc) == -22, "aead bad2")
    assert(io_aead(0, iv_b.data, iv_b.data, aad_b.data, pt_b.data, 0, 0, enc) == -22, "aead bad3")
    assert(io_aead(0, k, iv_b.data, aad_b.data, pt_b.data, 2, 114, enc) == -22, "aead bad4")
    assert(io_aead(0, k, iv_b.data, aad_b.data, pt_b.data, -1, 114, enc) == -22, "aead bad5")
    assert(io_aead(0, k, iv_b.data, aad_b.data, pt_b.data, 0, 114, dec) == -22, "aead bad6")
    assert(io_aead(0, k, iv_b.data, aad_b.data, pt_b.data, 0, 2, pt_b.data) == -22, "aead bad7")
    assert(io_aead(2, k, iv_b.data, aad_b.data, pt_b.data, 0, 2, dec) == -22, "aead bad8")

    // Golden gzip bytes for "factor" * 40 (mtime=0)
    let gz = hex_to_buf("1f8b08000000000000034b4b4c2ec92f4a1b3124004b316ab6f0000000")
    mut b = u8_buf(gz.len + 2)
    b[0] = 46; buf_copy(b, 1, gz.data, 0, gz.len); b[gz.len + 1] = 33
    mut plain = u8_buf(240)
    mut v = u8_buf(300)
    let gn = io_gzip(1, b, 1, gz.len, plain)
    let gm = io_gzip(10, plain, 0, gn, v)
    assert(gn == 240 && u8_eq(plain, 234, 6, "factor") != 0, "gzip inflate")
    assert(gm > 0 && gm < 100, "gzip deflate size")
    assert(io_gzip(1, v, 0, gm, plain) == 240, "gzip roundtrip")
    assert(io_gzip(1, v, 0, gm + 1, plain) == -22, "gzip +1")
    assert(io_gzip(1, v, 0, gm - 1, plain) == -22, "gzip -1")
    assert(io_gzip(1, v, 0, gm, u8_buf(239)) == -22, "gzip short dst")
    assert(io_gzip(1, b, 1, gz.len, b) == -22, "gzip overlap")
    assert(io_gzip(1, b, -1, 4, plain) == -22, "gzip neg off")
    return 0
}

fn test_branch_and_depth(rush: str, out_p: str, err_p: str) {
    // 100-branch fn succeeds, 200-branch fn fails
    mut b100 = buf_new(4096)
    buf_str(b100, "fn f(x) {")
    for i in irange(0, 100) {
        buf_str(b100, "if x == "); buf_int(b100, i); buf_str(b100, " { return "); buf_int(b100, i + 1); buf_str(b100, " }")
        buf_byte(b100, 10)
    }
    buf_str(b100, "return -1 }; f(89)")
    run_eval_expect(rush, out_p, err_p, buf_to_str(b100), "90")

    mut b200 = buf_new(8192)
    buf_str(b200, "fn f(x) {")
    for i in irange(0, 200) {
        buf_str(b200, "if x == "); buf_int(b200, i % 100); buf_str(b200, " { return "); buf_int(b200, (i % 100) + 1); buf_str(b200, " }")
        buf_byte(b200, 10)
    }
    buf_str(b200, "return -1 }; f(89)")
    mut c2 = buf_new(8400)
    buf_cstr(c2, rush); buf_cstr(c2, "--io"); buf_cstr(c2, "-e"); buf_cstr(c2, buf_to_str(b200))
    let ofd = io_open(out_p, 5); io_truncate(ofd, 0)
    let efd = io_open(err_p, 5); io_truncate(efd, 0)
    let rc2 = io_run(c2.data, c2.len, ofd, efd)
    io_close(ofd); io_close(efd)
    assert(rc2 == 1, "200-branch should fail")

    // 180-deep call chain
    mut ch = buf_new(8192)
    for i in irange(0, 180) {
        buf_str(ch, "fn f"); buf_int(ch, i); buf_str(ch, "(x) { return f"); buf_int(ch, i + 1); buf_line(ch, "(x)+1 }")
    }
    buf_line(ch, "fn f180(x) { return x }")
    buf_str(ch, "f0(22)")
    run_eval_expect(rush, out_p, err_p, buf_to_str(ch), "202")

    // 80 structs + 8-arg fn
    mut ty = buf_new(4096)
    for i in irange(0, 80) {
        buf_str(ty, "struct T"); buf_int(ty, i); buf_line(ty, " { n:int }")
    }
    buf_line(ty, "fn high(a,b,c,d,e,f,g,h) { return a.n + int(g) + h.n }")
    buf_str(ty, "high(T78 {n:11},2,3,4,5,6,7.75,T79 {n:4})")
    run_eval_expect(rush, out_p, err_p, buf_to_str(ty), "22")
    return 0
}

fn test_utf8_diag_offset(rush: str, out_p: str, err_p: str) {
    mut src = buf_new(256)
    buf_line(src, "// тест")
    buf_line(src, "fn normal(x:int) -> int {return x+1}")
    buf_line(src, "fn wrong() -> int {return missing+normal(7)}")
    buf_line(src, "fn caller() -> int {return wrong()+normal(2)}")
    buf_str(src, "caller()")
    let off = u8_find(src.data, 0, src.len, "missing")
    mut want = buf_new(64)
    buf_str(want, "source byte "); buf_int(want, off); buf_byte(want, 10)
    let want_s = buf_to_str(want)

    for mode_i in irange(0, 2) {
        mut c = buf_new(512)
        buf_cstr(c, rush); buf_cstr(c, "--io")
        if mode_i == 1 { buf_cstr(c, "--emit-asm") }
        buf_cstr(c, "-e"); buf_cstr(c, buf_to_str(src))
        let ofd = io_open(out_p, 5); io_truncate(ofd, 0)
        let efd = io_open(err_p, 5); io_truncate(efd, 0)
        let rc = io_run(c.data, c.len, ofd, efd)
        io_close(ofd); io_close(efd)
        let eb = read_all(err_p)
        assert(rc == 1 && u8_find(eb.data, 0, eb.len, want_s) >= 0, "utf8 nested diag offset mismatch")
    }
    return 0
}

fn test_fs_env_source_map(rush: str, tmp: str, out_p: str, err_p: str) {
    // File lifecycle, permissions, symlink O_NOFOLLOW, mkdir
    let fname = join_path(tmp, "name with spaces")
    let other = join_path(tmp, "moved")
    let fd = io_open(fname, 1)
    assert(fd >= 0 && io_open(fname, 1) < 0, "excl open")
    mut b = u8_buf(64)
    let wn = u8_write_str(b, 5, "abcde")
    assert(io_write(fd, b, 5, wn) == wn && io_sync(fd) == 0, "write/sync")
    assert(io_seek(fd, 0, 2) == wn && io_seek(fd, 0, 0) == 0, "seek")
    assert(io_pread(fd, b, 24, 3, 2) == 3 && u8_eq(b, 24, 3, "cde") != 0 && io_seek(fd, 0, 1) == 0, "pread")
    assert(io_pread(fd, b, 24, 1, -1) == -22 && io_pread(fd, b, 64, 1, 1) == -22, "pread bounds")
    assert(io_read(fd, b, 32, 16) == wn && u8_eq(b, 32, 5, "abcde") != 0, "read")
    assert(io_truncate(fd, 3) == 0 && io_close(fd) == 0, "trunc/close")
    assert(io_open(fname, 2) < 0, "excl exists")
    assert(io_rename(fname, other) == 0, "rename")
    assert(io_stat(fname, 0) < 0, "old gone")
    let moved_b = read_all(other)
    assert(moved_b.len == 3 && u8_eq(moved_b.data, 0, 3, "abc") != 0, "moved content")
    assert((io_stat(other, 1) & 63) == 0, "mode 0600")

    mut ln_c = buf_new(256)
    buf_cstr(ln_c, "/bin/ln"); buf_cstr(ln_c, "-s"); buf_cstr(ln_c, other); buf_cstr(ln_c, fname)
    assert(io_run(ln_c.data, ln_c.len, -1, -1) == 0, "ln -s")
    assert(io_open(fname, 1) < 0, "O_NOFOLLOW symlink")

    let sub = join_path(tmp, "new")
    assert(io_mkdir(sub) == 0 && (io_stat(sub, 1) & 61440) == 16384, "mkdir")

    // listdir & stat
    let ldir = join_path(tmp, "ldir")
    assert(io_mkdir(ldir) == 0, "mkdir ldir")
    assert(io_listdir(ldir, u8_buf(8)) == 0, "empty listdir")
    let f_abc = join_path(ldir, "abc")
    mut db = buf_new(8); buf_str(db, "data")
    write_all(f_abc, db.data, db.len)
    assert(io_listdir(ldir, u8_buf(4)) == -34, "listdir ERANGE")
    mut lb = u8_buf(5)
    assert(io_listdir(ldir, lb) == 5 && lb[0] == 8 && u8_eq(lb, 1, 3, "abc") != 0 && lb[4] == 0, "listdir entry")
    assert(io_stat(f_abc, 0) == 4 && (io_stat(ldir, 1) & 61440) == 16384, "stat size/dir")
    assert(io_stat(ldir, 2) > 1000000000 && io_stat(f_abc, 3) > 0, "stat mtime/ino")
    assert(io_stat(join_path(ldir, "none"), 0) == -2, "stat ENOENT")

    // env via /usr/bin/env
    mut ec = buf_new(256)
    buf_cstr(ec, "/usr/bin/env"); buf_cstr(ec, "RUSH_IO_TEST_VALUE=abc")
    buf_cstr(ec, rush); buf_cstr(ec, "--io"); buf_cstr(ec, "-e")
    mut eexpr = buf_new(64); buf_str(eexpr, "len(io_env("); buf_qstr(eexpr, "RUSH_IO_TEST_VALUE"); buf_str(eexpr, "))")
    buf_cstr(ec, buf_to_str(eexpr))
    let ofd = io_open(out_p, 5); io_truncate(ofd, 0)
    let efd = io_open(err_p, 5); io_truncate(efd, 0)
    let erc = io_run(ec.data, ec.len, ofd, efd)
    io_close(ofd); io_close(efd)
    assert(erc == 0 && str_eq(str_trim_buf(read_all(out_p)), "3") != 0, "io_env value")

    // lock probe io_open(..., 6)
    let lk = join_path(tmp, "LOCK")
    assert(io_open(lk, 6) == -2 && io_stat(lk, 0) < 0, "lock missing")
    write_all(lk, u8_buf(0), 0)
    let lfd = io_open(lk, 6)
    assert(lfd >= 0 && io_open(lk, 6) < 0 && io_close(lfd) == 0, "lock excl")

    // io_source with UTF-8 filename
    let utf_p = join_path(tmp, "source поведение.r")
    mut ucode = buf_new(32); buf_str(ucode, "len(io_source())")
    write_all(utf_p, ucode.data, ucode.len)
    mut sc = buf_new(256)
    buf_cstr(sc, rush); buf_cstr(sc, "--io"); buf_cstr(sc, utf_p)
    let sofd = io_open(out_p, 5); io_truncate(sofd, 0)
    let sefd = io_open(err_p, 5); io_truncate(sefd, 0)
    let src_rc = io_run(sc.data, sc.len, sofd, sefd)
    io_close(sofd); io_close(sefd)
    mut want_len = buf_new(16); buf_int(want_len, len(utf_p))
    assert(src_rc == 0 && str_eq(str_trim_buf(read_all(out_p)), buf_to_str(want_len)) != 0, "io_source utf8")

    // io_map 2500-iter COW stress + file unchanged + io_rmdir
    let map_d = join_path(tmp, "mapd")
    assert(io_mkdir(map_d) == 0, "mkdir mapd")
    let map_f = join_path(map_d, "mapped")
    mut pat = u8_buf(65536)
    for i in irange(0, 65536) { pat[i] = i & 255 }
    write_all(map_f, pat, 65536)
    let mfd = io_open(map_f, 0)
    let mx = io_map(mfd, 0, 65536)
    mut mcnt = 0
    for i in irange(0, 2500) {
        io_region(17)
        mut ma = io_map(mfd, i + 1, 32769)
        if len(ma) == 32769 && ma[32768] == ((i + 1) & 255) { mcnt = mcnt + 1 }
        ma[0] = 42
        io_region(0)
        io_reset(17)
    }
    let mfail = len(io_map(mfd, -1, 1)) + len(io_map(mfd, 65536, 1)) + len(io_map(mfd, 1, -1)) + len(io_map(-1, 0, 1))
    io_close(mfd)
    assert(mcnt == 2500 && mx[137] == 137 && mfail == 0, "io_map stress")
    let reread = read_all(map_f)
    assert(reread.len == 65536 && io_compare(reread.data, 0, pat, 0, 65536) == 0, "io_map file unchanged")
    assert(io_rmdir(map_d) < 0, "rmdir non-empty")
    assert(io_unlink(map_f) == 0 && io_rmdir(map_d) == 0, "rmdir empty")
    return 0
}

let rush = io_realpath(io_arg(0))
assert(len(rush) > 0, "Usage: rush --io tests/rush/test_io.r -- <rush_bin>")
mut tmp_b = buf_new(128)
buf_str(tmp_b, "/tmp/rush_io_test_"); buf_int(tmp_b, io_now_ms()); buf_byte(tmp_b, 95); buf_int(tmp_b, io_serial())
let tmp = buf_to_str(tmp_b)
assert(io_mkdir(tmp) == 0, "mkdir tmp")
let out_p = join_path(tmp, "out.txt")
let err_p = join_path(tmp, "err.txt")

fn test_tls_mem_mtls_and_info(rush: str, tmp: str, out_p: str, err_p: str) {
    // io_run accepts an executable path. A bare name silently skipped
    // this test even on machines with OpenSSL installed.
    let openssl = if io_stat("/opt/homebrew/opt/openssl@3/bin/openssl",1) >= 0 {
        "/opt/homebrew/opt/openssl@3/bin/openssl"
    } else if io_stat("/usr/local/opt/openssl@3/bin/openssl",1) >= 0 {
        "/usr/local/opt/openssl@3/bin/openssl"
    } else { "/usr/bin/openssl" }
    let probe = io_tls_make(2, "", "")
    if probe == -2 { return 0 }
    assert(probe > 0 && io_tls_free(probe) == 0, "tls_mem OpenSSL init")
    let ca_cert_p = join_path(tmp, "ca.crt")
    let srv_key_p = join_path(tmp, "srv.key")
    mut args = buf_new(256)
    buf_cstr(args, openssl); buf_cstr(args, "req"); buf_cstr(args, "-x509")
    buf_cstr(args, "-newkey"); buf_cstr(args, "ed25519"); buf_cstr(args, "-nodes")
    buf_cstr(args, "-keyout"); buf_cstr(args, srv_key_p)
    buf_cstr(args, "-out"); buf_cstr(args, ca_cert_p)
    buf_cstr(args, "-days"); buf_cstr(args, "1")
    buf_cstr(args, "-subj"); buf_cstr(args, "/CN=127.0.0.1")
    buf_cstr(args, "-addext"); buf_cstr(args, "subjectAltName=IP:127.0.0.1")
    let ofd = io_open(out_p, 5); io_truncate(ofd, 0)
    let efd = io_open(err_p, 5); io_truncate(efd, 0)
    let rc = io_run(args.data, args.len, ofd, efd)
    io_close(ofd); io_close(efd)
    assert(rc == 0, "tls_mem generate certificate")

    let ca_b = read_all(ca_cert_p)
    let key_b = read_all(srv_key_p)
    assert(ca_b.len > 0 && key_b.len > 0, "tls_mem read pem")

    let sctx = io_tls_make_mem(0, ca_b.data, ca_b.len, key_b.data, key_b.len)
    assert(sctx > 0, "io_tls_make_mem server")
    assert(io_tls_set_client_ca(sctx, ca_b.data, ca_b.len, 1) == 0, "io_tls_set_client_ca")

    let cctx = io_tls_make_mem(1, ca_b.data, ca_b.len, u8_buf(0), 0)
    assert(cctx > 0, "io_tls_make_mem client")
    assert(io_tls_set_identity(cctx, ca_b.data, ca_b.len, key_b.data, key_b.len) == 0, "io_tls_set_identity")

    // Invalid args checks
    assert(io_tls_make_mem(9, ca_b.data, ca_b.len, key_b.data, key_b.len) < 0, "tls_mem bad mode")
    assert(io_tls_set_identity(0, ca_b.data, ca_b.len, key_b.data, key_b.len) < 0, "tls_id bad handle")
    assert(io_tls_set_client_ca(0, ca_b.data, ca_b.len, 1) < 0, "tls_ca bad handle")

    // Valid mTLS loopback handshake + peer cert DER + version/cipher info
    let lis = io_listen("127.0.0.1", 0, 4)
    assert(lis >= 0, "tls_mem listen")
    let port = io_socket(lis, 1)
    let cfd = io_net_dial("127.0.0.1", port, 2000)
    let sfd = io_net_accept(lis, 2000)
    assert(cfd >= 0 && sfd >= 0, "tls_mem accept")

    // A valid first certificate must not mask a malformed second block.
    mut bad = buf_new(ca_b.len + 128)
    buf_str(bad, buf_to_str(ca_b))
    buf_line(bad, "-----BEGIN CERTIFICATE-----")
    buf_line(bad, "!!")
    buf_line(bad, "-----END CERTIFICATE-----")
    assert(io_tls_make_mem(1, bad.data, bad.len, u8_buf(0), 0) == -22, "reject incomplete CA bundle")
    assert(io_tls_make_mem(0, bad.data, bad.len, key_b.data, key_b.len) == -22, "reject incomplete identity chain")
    let invalid = io_tls_make_mem(0, ca_b.data, ca_b.len, key_b.data, key_b.len)
    assert(invalid > 0 && io_tls_set_client_ca(invalid, bad.data, bad.len, 1) == -22, "reject partial client CA update")
    assert(io_tls_alpn(invalid, "h2") == -22, "reject alpn on failed context")
    assert(io_tls_start(invalid, sfd, "") == -22 && io_tls_free(invalid) == 0, "discard partial client CA context")

    let st = io_tls_start(sctx, sfd, "")
    let ct = io_tls_start(cctx, cfd, "127.0.0.1")
    assert(st > 0 && ct > 0, "tls_mem start")
    assert(io_tls_alpn(sctx, "h2") == -22, "reject alpn after tls start")

    mut dummy = u8_buf(16)
    mut s_done = 0
    mut c_done = 0
    mut it = 0
    while (s_done == 0 || c_done == 0) && it < 200 {
        if c_done == 0 {
            let rc1 = io_tls_step(ct, 0, dummy, 0, 1)
            if rc1 == 1 { c_done = 1 } else if rc1 != -35 && rc1 != -36 { break }
        }
        if s_done == 0 {
            let rc2 = io_tls_step(st, 0, dummy, 0, 1)
            if rc2 == 1 { s_done = 1 } else if rc2 != -35 && rc2 != -36 { break }
        }
        it += 1
    }
    assert(s_done == 1 && c_done == 1, "tls_mem mTLS handshake")

    mut der = u8_buf(8192)
    let c_peer_n = io_tls_peer_cert(ct, der, 8192)
    let s_peer_n = io_tls_peer_cert(st, der, 8192)
    assert(c_peer_n > 100 && s_peer_n > 100, "io_tls_peer_cert mTLS")
    assert(io_tls_peer_cert(ct, der, 8) == -106, "io_tls_peer_cert too small")
    assert(len(io_tls_info(ct, 0)) > 0, "io_tls_info version")
    assert(len(io_tls_info(ct, 1)) > 0, "io_tls_info cipher")

    io_tls_free(ct); io_tls_free(st); io_close(cfd); io_close(sfd)

    // Negative check: client without cert must be rejected when require_client_cert = 1
    let cctx_nocert = io_tls_make_mem(1, ca_b.data, ca_b.len, u8_buf(0), 0)
    let cfd2 = io_net_dial("127.0.0.1", port, 2000)
    let sfd2 = io_net_accept(lis, 2000)
    let st2 = io_tls_start(sctx, sfd2, "")
    let ct2 = io_tls_start(cctx_nocert, cfd2, "127.0.0.1")
    mut s_ok2 = 0
    mut s_err2 = 0
    it = 0
    while s_ok2 == 0 && s_err2 == 0 && it < 200 {
        let _r1 = io_tls_step(ct2, 0, dummy, 0, 1)
        let r2 = io_tls_step(st2, 0, dummy, 0, 1)
        if r2 == 1 { s_ok2 = 1 } else if r2 != -35 && r2 != -36 { s_err2 = 1 }
        it += 1
    }
    assert(s_ok2 == 0, "tls_mem reject missing client cert")
    io_tls_free(ct2); io_tls_free(st2); io_close(cfd2); io_close(sfd2)
    io_tls_free(cctx_nocert); io_tls_free(cctx); io_tls_free(sctx); io_close(lis)
    io_unlink(ca_cert_p); io_unlink(srv_key_p)
    return 0
}

test_sha_hmac()
test_aead_and_gzip()
test_branch_and_depth(rush, out_p, err_p)
test_utf8_diag_offset(rush, out_p, err_p)
test_fs_env_source_map(rush, tmp, out_p, err_p)
test_tls_mem_mtls_and_info(rush, tmp, out_p, err_p)

mut rm_cmd = buf_new(256)
buf_cstr(rm_cmd, "/bin/rm"); buf_cstr(rm_cmd, "-rf"); buf_cstr(rm_cmd, tmp)
io_run(rm_cmd.data, rm_cmd.len, -1, -1)

mut ok = buf_new(128)
buf_line(ok, "I/O stateful, crypto, AEAD, gzip, fs, env, source, and mmap tests passed (pure Rush)")
io_write(1, ok.data, 0, ok.len)
0
