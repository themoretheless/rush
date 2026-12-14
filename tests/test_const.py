"""Tests for deep transitive const immutability and mutating-builtin guards (JIT, AOT, --check)."""
from pathlib import Path
import subprocess
import sys
import tempfile

build = Path(sys.argv[1]).resolve()
compiler = build / "rush-asm"


def run_jit_and_aot(work_dir: Path, name: str, src: str, expected: bytes, extra_flags=()):
    src_path = work_dir / f"{name}.r"
    src_path.write_text(src)

    chk = subprocess.run([compiler, *extra_flags, "--check", src_path], capture_output=True, timeout=10)
    assert chk.returncode == 0, (name, "check", chk.stderr)

    jit = subprocess.run([compiler, *extra_flags, src_path], capture_output=True, timeout=10)
    assert jit.returncode == 0 and jit.stdout == expected, (name, "jit", jit)

    asm_path = work_dir / f"{name}.s"
    exe_path = work_dir / f"{name}_aot"
    emit = subprocess.run([compiler, *extra_flags, "--emit-asm", src_path], capture_output=True, timeout=10)
    assert emit.returncode == 0, (name, "emit-asm", emit.stderr)
    asm_path.write_bytes(emit.stdout)
    subprocess.run(
        ["clang", "-arch", "arm64", "-Wl,-dead_strip", asm_path,
         build / "obj/aot_main.o", build / "librush_asm.a", "-o", exe_path],
        check=True, timeout=10,
    )
    aot = subprocess.run([exe_path], capture_output=True, timeout=10)
    assert aot.returncode == 0 and aot.stdout == expected, (name, "aot", aot)


def must_fail(src: str, desc: str, io_mode: bool = False):
    flags = ["--io"] if io_mode else []
    for mode in ("--check", "--emit-asm"):
        p = subprocess.run([compiler, *flags, mode, "-e", src], capture_output=True, timeout=10)
        assert p.returncode != 0, f"expected compile failure ({mode}) for {desc}, got rc=0"


with tempfile.TemporaryDirectory() as td:
    tmp = Path(td)

    # 1. Positive: deep const reads across structs, records, tuples, enums, arrays, generics, Vec3, if/match, read-only builtins
    run_jit_and_aot(tmp, "deep_const_reads", """
use math

struct Sub { x: int }
struct Holder { sub: Sub, arr: i64_buf }
enum Option<T> { None, Some(T) }
enum Result<T, E> { Ok(T), Err(E) }

fn read_box(b: const Sub) -> int { return b.x }
fn read_rec(r: const { pos: Sub, arr: i64_buf }) -> int {
  let { pos, arr } = r
  return pos.x + arr[0]
}
fn read_generic<T>(x: const T) -> const T { return x }
fn sum_first<A, B>(p: const (A, B)) -> int { return len(p.0) }
fn opt_arr0<T>(o: const Option<T>) -> int {
  return match o {
    Some(v) => len(v),
    None => 0
  }
}

let b1 = i64_buf(3); b1[0] = 10; b1[1] = 20; b1[2] = 30
let b2 = i64_buf(2); b2[0] = 4; b2[1] = 5
let h = Holder { sub: Sub { x: 7 }, arr: b1 }
let ch: const Holder = h
let s1 = ch.sub.x + ch.arr[1] + len(ch.arr)

let fb = f64_buf(4); fb[0] = 1.5; fb[1] = 2.5; fb[2] = 3.0; fb[3] = 4.0
let m = matrix(2, 2, fb)
let cm: const Matrix = m
let s2 = int(cm.data[0] + cm.data[1]) + int(buf_iter(cm.data) | sum())

let va = array(2, vec3(1, 2, 3)); va[1] = vec3(4, 5, 6)
let ca: const Vec3[] = va
let vs = ca[0] + ca[1]
let s3 = int(vs.x + vs.y + vs.z)

let r = { pos: Sub { x: 9 }, arr: b1 }
let cr: const { pos: Sub, arr: i64_buf } = r
let s4 = cr.pos.x + cr.arr[2] + read_rec(r)

let ct: const (i64_buf, Sub) = (b1, Sub { x: 5 })
let (ca_buf, ca_sub) = ct
let s5 = ct.0[0] + ct.1.x + ca_buf[1] + ca_sub.x

let co: const Option<i64_buf> = Option.Some(b1)
let s6 = match co {
  Some(arr) => arr[0] + arr[2],
  None => 0
}
let s7 = if let Some(arr) = co { arr[1] } else { 0 }

let cnested: const Option<Result<Sub, i64_buf>> = Option.Some(Result.Ok(Sub { x: 11 }))
let s8 = match cnested {
  Some(Ok(sb)) => sb.x,
  _ => 0
}

let ba = array(2, Sub { x: 3 }); ba[1] = Sub { x: 8 }
let cba: const Sub[] = ba
let s9 = read_box(cba[1]) + cba[0].x + read_box(read_generic<Sub>(Sub { x: 4 })) + sum_first(ct) + opt_arr0(co)

mut mc: const i64_buf = b1
mc = b2
let joined = if 1 { mc } else { b1 }
let s10 = joined[0] + joined[1]

// Read-only builtins with const src buffers
let ub = u8_buf(6); u8_write_str(ub, 0, "abccba")
let cub: const u8_buf = ub
let idx_b = u8_find(cub, 0, 6, "cc")
let eq_b = u8_eq(cub, 0, 6, "abccba")
let le_b = u8_le(cub, 0, 1)
let hb = u8_hash(cub, 0, 6)
let dst = i64_buf(3); let cb1: const i64_buf = b1
let copied = buf_copy(dst, 0, cb1, 0, 3)
let cfb: const f64_buf = fb
let fmm_a = f64_buf(4); buf_fill(fmm_a, 1.0)
let ca_mat: const f64_buf = fmm_a
let fmm_out = f64_buf(4)
f64_matmul(ca_mat, ca_mat, fmm_out, 2, 2, 2)
let gt_idx = i64_buf(4)
let n_gt = f64_filter_gt(cfb, 2.0, gt_idx)
let g_dst = i64_buf(2); let g_idx = i64_buf(2); g_idx[0] = 2; g_idx[1] = 0
let cg_idx: const i64_buf = g_idx
buf_gather(g_dst, cb1, cg_idx, 2)
let s11 = idx_b + eq_b + (if le_b == 97 { 1 } else { 0 }) + (if hb != 0 { 1 } else { 0 }) + copied + int(fmm_out[0]) + n_gt + g_dst[0] + g_dst[1]

s1 + s2 + s3 + s4 + s5 + s6 + s7 + s8 + s9 + s10 + s11
""", b"317\n")

    # 2. Positive: --io read-only builtins accept const source buffers while writing into mutable dst
    run_jit_and_aot(tmp, "const_io_readonly", """
let src = u8_buf(4); u8_write_str(src, 0, "rush")
let csrc: const u8_buf = src
let d1 = u8_buf(32)
io_sha256(csrc, 0, 4, d1)
let cmp_r = io_compare(csrc, 0, csrc, 0, 4)
let fvals = f64_buf(3); fvals[0] = 1.5; fvals[1] = 2.5; fvals[2] = 6.0
let cfvals: const f64_buf = fvals
let nsum = io_neumaier(cfvals, 0, 3)
let tok_out = i64_buf(16)
let nt = io_tokens(csrc, 4, tok_out)
let st = io_string(csrc, 0, 4)
(if cmp_r == 0 { 1 } else { 0 }) + int(nsum) + nt + len(st)
""", b"17\n", extra_flags=("--io",))

    # 3. Negative tests: deep const writes & escapes
    prefix = """
struct Sub { x: int }
struct Holder { sub: Sub, arr: i64_buf }
enum Option<T> { None, Some(T) }
enum Result<T, E> { Ok(T), Err(E) }
"""
    for desc, body in (
        ("direct const field write", "let c: const Sub = Sub { x: 1 }; c.x = 2"),
        ("nested const field write", "let c: const Holder = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; c.sub.x = 2"),
        ("nested const buf index write", "let c: const Holder = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; c.arr[0] = 2"),
        ("const sub alias write", "let c: const Holder = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; let s = c.sub; s.x = 2"),
        ("const arr alias write", "let c: const Holder = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; let a = c.arr; a[0] = 2"),
        ("const Matrix data write", "use math\nlet cm: const Matrix = matrix(1, 1, f64_buf(1)); cm.data[0] = 1.0"),
        ("const record nested write", "let cr: const { pos: Sub, arr: i64_buf } = { pos: Sub { x: 1 }, arr: i64_buf(2) }; cr.pos.x = 2"),
        ("const record arr index write", "let cr: const { pos: Sub, arr: i64_buf } = { pos: Sub { x: 1 }, arr: i64_buf(2) }; cr.arr[0] = 2"),
        ("const record destructured sub write", "let cr: const { pos: Sub, arr: i64_buf } = { pos: Sub { x: 1 }, arr: i64_buf(2) }; let { pos, arr } = cr; pos.x = 2"),
        ("const record destructured arr write", "let cr: const { pos: Sub, arr: i64_buf } = { pos: Sub { x: 1 }, arr: i64_buf(2) }; let { pos, arr } = cr; arr[0] = 2"),
        ("const tuple destructured buf write", "let ct: const (i64_buf, Sub) = (i64_buf(2), Sub { x: 1 }); let (a, b) = ct; a[0] = 2"),
        ("const tuple destructured struct write", "let ct: const (i64_buf, Sub) = (i64_buf(2), Sub { x: 1 }); let (a, b) = ct; b.x = 2"),
        ("const nested tuple destructure write", "let nt: const (int, (Sub, i64_buf)) = (1, (Sub { x: 1 }, i64_buf(2))); let (_, (s, b)) = nt; b[0] = 3"),
        ("const tuple .1 field write", "let ct: const (i64_buf, Sub) = (i64_buf(2), Sub { x: 1 }); let s = ct.1; s.x = 2"),
        ("const enum match payload write", "let co: const Option<i64_buf> = Option.Some(i64_buf(2)); match co { Some(b) => { b[0] = 1 }, None => {} }"),
        ("const enum if let payload write", "let co: const Option<i64_buf> = Option.Some(i64_buf(2)); if let Some(b) = co { b[0] = 1 }"),
        ("const nested enum match payload write", "let co: const Option<Result<Sub, i64_buf>> = Option.Some(Result.Ok(Sub { x: 1 })); match co { Some(Ok(s)) => { s.x = 2 }, _ => {} }"),
        ("const array element field write", "let a = array(2, Sub { x: 1 }); let ca: const Sub[] = a; let s = ca[0]; s.x = 2"),
        ("const struct spread escape", "let c: const Holder = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; Holder { ..c }"),
        ("const generic struct spread escape", "struct GBox<T> { v: T }; let c: const GBox<int> = GBox { v: 1 }; GBox { ..c }"),
        ("mut var downgrade to const", "mut b = i64_buf(2); let c: const i64_buf = b; b = c"),
        ("if join const write", "let cb: const i64_buf = i64_buf(2); let mb = i64_buf(2); let x = if 1 { cb } else { mb }; x[0] = 1"),
        ("generic expects mutable tuple rejected", "fn f<A, B>(p: (A, B)) -> int { return 0 }; let ct: const (int, int) = (1, 2); f(ct)"),
        ("generic expects mutable record rejected", "fn f<T>(r: { x: T }) -> int { return 0 }; let cr: const { x: i64_buf } = { x: i64_buf(1) }; f(cr)"),
        ("generic expects mutable enum rejected", "fn f<T>(o: Option<T>) -> int { return 0 }; let co: const Option<int> = Option.Some(1); f(co)"),
        ("invalid const int", "let x: const int = 1; x"),
        ("invalid const str", 'let x: const str = "hi"; x'),
        ("invalid const const", "let x: const const i64_buf = i64_buf(1); x"),
        ("invalid const Task", "async fn g() -> int { return 1 }\nlet t: const Task<int> = g(); t"),
        ("u8_write_str const dst", 'let ub: const u8_buf = u8_buf(8); u8_write_str(ub, 0, "hi")'),
        ("u8_write_int const dst", "let ub: const u8_buf = u8_buf(8); u8_write_int(ub, 0, 42)"),
        ("u8_gram_add const keys", "let cb: const i64_buf = i64_buf(8); u8_gram_add(u8_buf(8), 0, 4, 2, 0, cb, i64_buf(8), i64_buf(24))"),
        ("u8_gram_add const counts", "let cb: const i64_buf = i64_buf(8); u8_gram_add(u8_buf(8), 0, 4, 2, 0, i64_buf(8), cb, i64_buf(24))"),
        ("u8_gram_add const state", "let cb: const i64_buf = i64_buf(24); u8_gram_add(u8_buf(8), 0, 4, 2, 0, i64_buf(8), i64_buf(8), cb)"),
        ("buf_gather const dst", "let cd: const i64_buf = i64_buf(2); buf_gather(cd, i64_buf(4), i64_buf(2), 2)"),
        ("buf_gather2 const dst", "let cd: const i64_buf = i64_buf(2); buf_gather2(cd, i64_buf(4), i64_buf(2), i64_buf(2), 2)"),
        ("buf_gather_join3 const dst0", "let cd: const i64_buf = i64_buf(2); buf_gather_join3(cd, i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2))"),
        ("buf_gather_join3 const dst1", "let cd: const i64_buf = i64_buf(2); buf_gather_join3(i64_buf(2), cd, i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2))"),
        ("buf_gather_join3 const dst2", "let cd: const i64_buf = i64_buf(2); buf_gather_join3(i64_buf(2), i64_buf(2), cd, i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2))"),
        ("f64_filter_gt const out_idx", "let co: const i64_buf = i64_buf(4); f64_filter_gt(f64_buf(4), 0.0, co)"),
        ("f64_scatter_add const dst", "let cd: const f64_buf = f64_buf(4); f64_scatter_add(cd, i64_buf(2), f64_buf(2), 2)"),
        ("collect_into const dst", "let cd: const i64_buf = i64_buf(4); range_iter(0, 4) | collect_into(cd)"),
    ):
        must_fail(prefix + body + "\n0", desc, io_mode=False)

    # 4. Negative --io builtins with const destination buffers
    for desc, body in (
        ("io_read const dst", "let c: const u8_buf = u8_buf(8); io_read(0, c, 0, 8)"),
        ("io_pread const dst", "let c: const u8_buf = u8_buf(8); io_pread(0, c, 0, 8, 0)"),
        ("io_net_read const dst", "let c: const u8_buf = u8_buf(8); io_net_read(0, c, 0, 8, 1)"),
        ("io_quic_read const dst", "let c: const u8_buf = u8_buf(8); io_quic_read(0, c, 0, 8, 1)"),
        ("io_tls_step const buf", "let c: const u8_buf = u8_buf(8); io_tls_step(0, 1, c, 0, 8)"),
        ("io_tls_net const buf", "let c: const u8_buf = u8_buf(8); io_tls_net(0, 1, c, 0, 8, 1)"),
        ("io_random const dst", "let c: const u8_buf = u8_buf(8); io_random(c, 0, 8)"),
        ("io_poll const dst", "let c: const u8_buf = u8_buf(8); io_poll(c, 1, 0)"),
        ("io_sha256 const dst", "let c: const u8_buf = u8_buf(32); io_sha256(u8_buf(4), 0, 4, c)"),
        ("io_hmac256 const dst", "let c: const u8_buf = u8_buf(32); io_hmac256(u8_buf(4), 4, u8_buf(4), 4, c)"),
        ("io_aead const dst", "let c: const u8_buf = u8_buf(32); io_aead(0, u8_buf(32), u8_buf(12), u8_buf(0), u8_buf(4), 0, 4, c)"),
        ("io_zstd const dst", "let c: const u8_buf = u8_buf(32); io_zstd(1, u8_buf(8), 0, 8, c)"),
        ("io_gzip const dst", "let c: const u8_buf = u8_buf(32); io_gzip(1, u8_buf(8), 0, 8, c)"),
        ("io_tokens const dst", "let c: const i64_buf = i64_buf(16); io_tokens(u8_buf(4), 4, c)"),
        ("io_mask64 const dst", "let c: const i64_buf = i64_buf(4); io_mask64(i64_buf(4), 0, 4, 0, 1, c)"),
        ("io_compact64 const dst", "let c: const i64_buf = i64_buf(4); io_compact64(i64_buf(4), 0, 4, i64_buf(1), c)"),
        ("io_ramp64 const dst", "let c: const i64_buf = i64_buf(4); io_ramp64(c, 0, 4, 0, 1, 0)"),
        ("io_format const dst", "let c: const u8_buf = u8_buf(16); io_format(c, 0, 1.5)"),
        ("io_short32 const dst", "let c: const u8_buf = u8_buf(16); io_short32(c, 0, 1.5)"),
        ("io_shortest const dst", "let c: const u8_buf = u8_buf(32); io_shortest(c, 0, 1.5)"),
        ("io_concat8 const dst", "let c: const u8_buf = u8_buf(16); io_concat8(c, 0, u8_buf(8), i64_buf(2))"),
        ("io_gather8 const dst5", "let c: const u8_buf = u8_buf(16); io_gather8(u8_buf(8), i64_buf(4), i64_buf(2), 0, 1, c, i64_buf(2), i64_buf(2))"),
        ("io_gather8 const dst6", "let c: const i64_buf = i64_buf(2); io_gather8(u8_buf(8), i64_buf(4), i64_buf(2), 0, 1, u8_buf(16), c, i64_buf(2))"),
        ("io_gather8 const dst7", "let c: const i64_buf = i64_buf(2); io_gather8(u8_buf(8), i64_buf(4), i64_buf(2), 0, 1, u8_buf(16), i64_buf(2), c)"),
        ("io_top64 const ids", "let c: const i64_buf = i64_buf(4); io_top64(f64_buf(4), u8_buf(4), 4, c, f64_buf(4), 2)"),
        ("io_top64 const sel", "let c: const f64_buf = f64_buf(4); io_top64(f64_buf(4), u8_buf(4), 4, i64_buf(4), c, 2)"),
        ("io_matvec8 const out", "let c: const f64_buf = f64_buf(4); io_matvec8(u8_buf(4), 0, u8_buf(16), 4, 2, 4, f64_buf(2), c)"),
        ("io_unit8 const out", "let c: const u8_buf = u8_buf(8); io_unit8(u8_buf(16), 0, c, 0, 4)"),
        ("io_pack_i8 const out", "let c: const u8_buf = u8_buf(8); io_pack_i8(u8_buf(16), 0, c, 0, 4)"),
        ("io_normalize32 const out", "let c: const u8_buf = u8_buf(16); io_normalize32(f64_buf(4), c, 0, 4)"),
        ("io_ip_bytes const dst", 'let c: const u8_buf = u8_buf(16); io_ip_bytes("127.0.0.1", c)'),
        ("io_listdir const dst", 'let c: const u8_buf = u8_buf(64); io_listdir(".", c)'),
        ("io_template const struct", "struct S { x: int }; let c: const S = S { x: 1 }; io_template(c)"),
    ):
        must_fail(body + "\n0", desc, io_mode=True)

print("Deep const immutability (JIT, AOT, --io) and 75 negative diagnostics passed")
