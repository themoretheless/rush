"""Tests for Rust-style default-readonly let, mut bindings/params, auto-move, and thread-safety."""
from pathlib import Path
import subprocess
import sys
import tempfile

build = Path(sys.argv[1]).resolve()
compiler = build / "rush"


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

    # 1. Positive: default-readonly let across structs, records, tuples, enums, arrays, generics, Vec3, builtins
    run_jit_and_aot(tmp, "deep_let_readonly", """
use math

struct Sub { x: int }
struct Holder { sub: Sub, arr: i64_buf }
enum Option<T> { None, Some(T) }
enum Result<T, E> { Ok(T), Err(E) }

fn read_box(b: Sub) -> int { return b.x }
fn read_rec(r: { pos: Sub, arr: i64_buf }) -> int {
  let { pos, arr } = r
  return pos.x + arr[0]
}
fn read_generic<T>(x: T) -> readonly T { return x }
fn sum_first<A, B>(p: (A, B)) -> int { return len(p.0) }
fn opt_arr0<T>(o: Option<T>) -> int {
  return match o {
    Some(v) => len(v),
    None => 0
  }
}

mut b1_m = i64_buf(3); b1_m[0] = 10; b1_m[1] = 20; b1_m[2] = 30
let b1 = b1_m
mut b2_m = i64_buf(2); b2_m[0] = 4; b2_m[1] = 5
let b2 = b2_m
mut b_ch = i64_buf(3); b_ch[0] = 10; b_ch[1] = 20; b_ch[2] = 30
let ch = Holder { sub: Sub { x: 7 }, arr: b_ch }
let s1 = ch.sub.x + ch.arr[1] + len(ch.arr)

mut fb_m = f64_buf(4); fb_m[0] = 1.5; fb_m[1] = 2.5; fb_m[2] = 3.0; fb_m[3] = 4.0
let cm = matrix(2, 2, fb_m)
let fb = fb_m
let s2 = int(cm.data[0] + cm.data[1]) + int(buf_iter(cm.data) | sum())

mut va_m = array(2, vec3(1, 2, 3)); va_m[1] = vec3(4, 5, 6)
let ca = va_m
let vs = ca[0] + ca[1]
let s3 = int(vs.x + vs.y + vs.z)

mut b_cr = i64_buf(3); b_cr[0] = 10; b_cr[1] = 20; b_cr[2] = 30
let cr = { pos: Sub { x: 9 }, arr: b_cr }
let s4 = cr.pos.x + cr.arr[2] + read_rec(cr)

mut b_ct = i64_buf(3); b_ct[0] = 10; b_ct[1] = 20; b_ct[2] = 30
let ct = (b_ct, Sub { x: 5 })
let (ca_buf, ca_sub) = ct
let s5 = ct.0[0] + ct.1.x + ca_buf[1] + ca_sub.x

mut b_co = i64_buf(3); b_co[0] = 10; b_co[1] = 20; b_co[2] = 30
let co = Option.Some(b_co)
let s6 = match co {
  Some(arr) => arr[0] + arr[2],
  None => 0
}
let s7 = if let Some(arr) = co { arr[1] } else { 0 }

let cnested = Option.Some(Result<Sub, i64_buf>.Ok(Sub { x: 11 }))
let s8 = match cnested {
  Some(Ok(sb)) => sb.x,
  _ => 0
}

mut ba_m = array(2, Sub { x: 3 }); ba_m[1] = Sub { x: 8 }
let cba = ba_m
let s9 = read_box(cba[1]) + cba[0].x + read_box(read_generic<Sub>(Sub { x: 4 })) + sum_first(ct) + opt_arr0(co)

mut mc: readonly i64_buf = b1
mc = b2
let joined = if 1 { mc } else { b1 }
let s10 = joined[0] + joined[1]

// Read-only builtins with let buffers
mut ub_m = u8_buf(6); u8_write_str(ub_m, 0, "abccba")
let cub = ub_m
let idx_b = u8_find(cub, 0, 6, "cc")
let eq_b = u8_eq(cub, 0, 6, "abccba")
let le_b = u8_le(cub, 0, 1)
let hb = u8_hash(cub, 0, 6)
mut dst = i64_buf(3)
let copied = buf_copy(dst, 0, b1, 0, 3)
mut fmm_a_m = f64_buf(4); buf_fill(fmm_a_m, 1.0)
let ca_mat = fmm_a_m
mut fmm_out = f64_buf(4)
f64_matmul(ca_mat, ca_mat, fmm_out, 2, 2, 2)
mut gt_idx = i64_buf(4)
let n_gt = f64_filter_gt(fb, 2.0, gt_idx)
mut g_dst = i64_buf(2); mut g_idx_m = i64_buf(2); g_idx_m[0] = 2; g_idx_m[1] = 0
let cg_idx = g_idx_m
buf_gather(g_dst, b1, cg_idx, 2)
let s11 = idx_b + eq_b + (if le_b == 97 { 1 } else { 0 }) + (if hb != 0 { 1 } else { 0 }) + copied + int(fmm_out[0]) + n_gt + g_dst[0] + g_dst[1]

s1 + s2 + s3 + s4 + s5 + s6 + s7 + s8 + s9 + s10 + s11
""", b"317\n")

    # 2. Positive: --io read-only builtins accept let buffers while writing into mut dst
    run_jit_and_aot(tmp, "let_io_readonly", """
mut src_m = u8_buf(4); u8_write_str(src_m, 0, "rush")
let csrc = src_m
mut d1 = u8_buf(32)
io_sha256(csrc, 0, 4, d1)
let cmp_r = io_compare(csrc, 0, csrc, 0, 4)
mut fvals_m = f64_buf(3); fvals_m[0] = 1.5; fvals_m[1] = 2.5; fvals_m[2] = 6.0
let cfvals = fvals_m
let nsum = io_neumaier(cfvals, 0, 3)
mut tok_out = i64_buf(16)
let nt = io_tokens(csrc, 4, tok_out)
let st = io_string(csrc, 0, 4)
(if cmp_r == 0 { 1 } else { 0 }) + int(nsum) + nt + len(st)
""", b"17\n", extra_flags=("--io",))

    # 3. Positive JIT + AOT: Rust-style auto-move, mut transfer/params, destructuring, zero-copy spawn/par_for
    run_jit_and_aot(tmp, "rust_ownership_and_sync", """
use math

struct Sub { x: int }
struct Holder { sub: Sub, arr: i64_buf }
struct Box<T> { value: T }
enum Option<T> { None, Some(T) }

async fn sum_ro(b: i64_buf) -> int {
  return buf_iter(b) | sum()
}

fn fill_buf(mut b: i64_buf, val: int) -> int {
  buf_fill(b, val)
  return b[0]
}

fn bump_untyped(mut s) -> int {
  s.x += 5
  return s.x
}

fn add_box<T>(mut b: Box<T>, d: T) -> T {
  b.value = b.value + d
  return b.value
}

fn worker_consume(mut b: i64_buf) -> int {
  b[0] += 10
  return b[0] + b[1]
}

async fn pipe_inc(mut b: i64_buf) -> i64_buf {
  b[0] += 3
  return b
}

// Auto-move freeze + zero-copy multithreaded sharing across spawn & par_for
mut b = i64_buf(4); b[0] = 10; b[1] = 20; b[2] = 30; b[3] = 40
let ro = b
let t1 = spawn sum_ro(ro)
let t2 = spawn sum_ro(ro)
let par_total = atomic_i64(0)
par_for(0, 4, i => {
  par_total.add(ro[i])
})

// Shadowing freeze
mut shad_b = i64_buf(2); shad_b[0] = 8
let shad_b = shad_b

// Mutable transfer (mut b2 = mut_b)
mut b_src = i64_buf(2); b_src[0] = 1; b_src[1] = 2
mut b_dst = b_src
let fill_v = fill_buf(b_dst, 6)

// Mut param (untyped + generic)
mut sub_m = Sub { x: 4 }
let bump_v = bump_untyped(sub_m)
mut gb = Box { value: 10 }
let g_v = add_box(gb, 7)

// Container moves
mut hb_m = i64_buf(2); hb_m[0] = 7
let ch = Holder { sub: Sub { x: 5 }, arr: hb_m }

mut rb_m = i64_buf(1); rb_m[0] = 3
let cr = { pos: Sub { x: 3 }, arr: rb_m }

mut tb = i64_buf(1); tb[0] = 9
let ctup = (tb, Sub { x: 4 })

mut mb_a = i64_buf(1); mut mb_b = i64_buf(1)
mut (da, db) = (mb_a, mb_b)
da[0] = 5; db[0] = 6

mut ob_m = i64_buf(2)
mut mut_opt = Option.Some(ob_m)
let opt_mut_v = match mut_opt {
  Some(mut oa) => { oa[0] = 11; oa[0] },
  None => 0
}

// Array & fresh literal
let carr = array(2, Sub { x: 6 })
let fexpr = i64_buf(3)

// Inherently immutable Vec3 stays shareable without move across spawn & par_for
let v = vec3(1, 2, 3)
let v_arr = array(2, v)
let tv = spawn { int(v.x + v.y + v.z) }
par_for(0, 2, i => {
  par_total.add(int(v.x))
})

// Single-owner mut transfer into spawn fn, spawn block, and pipe async fn
mut b2 = i64_buf(2); b2[0] = 2; b2[1] = 3
let wres = await (spawn worker_consume(b2))

mut pb = i64_buf(1); pb[0] = 4
mut pb2 = await (pb | pipe_inc)
let pipe_v = pb2[0]

mut sb_in = i64_buf(2); sb_in[0] = 12; sb_in[1] = 13
let sb_out = await (spawn {
  mut owned = sb_in
  owned[0] += 5
  owned
})

// Reassignment & control flow
mut mb = i64_buf(2); mb[0] = 1
let mro = mb
mb = i64_buf(3); mb[0] = 7

mut bcond = i64_buf(2)
let cond_v = if 0 {
  let br = bcond
  br[0]
} else {
  bcond[0] = 9
  bcond[0]
}

mut loop_sum = 0
for i in irange(0, 4) {
  mut lbuf = i64_buf(1)
  lbuf[0] = i + 1
  let lro = lbuf
  loop_sum += lro[0]
}

(await t1) + (await t2) + par_total.load() + shad_b[0] + fill_v + bump_v + g_v +
  ch.sub.x + ch.arr[0] + cr.pos.x + ctup.0[0] + ctup.1.x + da[0] + db[0] +
  opt_mut_v + carr[0].x + len(fexpr) + int(v_arr[1].z) + (await tv) + wres +
  pipe_v + sb_out[0] + mro[0] + mb[0] + cond_v + loop_sum
""", b"476\n", extra_flags=("--threads", "4"))

    # 4. Positive JIT + AOT: atomic_i64 free functions, UFCS methods, containers, and multicore contention
    run_jit_and_aot(tmp, "atomics_lse", """
enum Option<T> { None, Some(T) }
readonly struct Shared { cnt: atomic_i64 }

fn pass_through<T>(x: T) -> T { return x }

fn cas_inc(a: atomic_i64, times: int) -> int {
  for i in irange(0, times) {
    mut done = 0
    while !done {
      let old = a.load()
      done = a.cas(old, old + 1)
    }
  }
  return a.load()
}

let a = atomic_i64(10)
let prev_add = atomic_add(a, 5)
let prev_sub = a.sub(3)
let prev_swap = a.swap(20)
let cas_fail = a.cas(99, 100)
let cas_ok = atomic_cas(a, 20, 42)
let loaded = atomic_load(a)
atomic_store(a, 7)
let stored = a.load()
let cs = Shared { cnt: atomic_i64(0) }
cs.cnt.add(4)
let opt = Option.Some(atomic_i64(1))
let o_val = if let Some(oa) = opt { oa.add(2) } else { 0 }
let tup = (atomic_i64(3), 1)
let rec = { atom: atomic_i64(6) }
let gid = pass_through(atomic_i64(5))

// Multi-core contention stress test: par_for ldaddal + 4 concurrent spawn CAS loops
let par_cnt = atomic_i64(0)
par_for(0, 4000, i => {
  par_cnt.add(1)
})

let cas_cnt = atomic_i64(0)
let f1 = spawn cas_inc(cas_cnt, 500)
let f2 = spawn cas_inc(cas_cnt, 500)
let f3 = spawn cas_inc(cas_cnt, 500)
let f4 = spawn cas_inc(cas_cnt, 500)
let _d1 = await f1
let _d2 = await f2
let _d3 = await f3
let _d4 = await f4

prev_add + prev_sub + prev_swap + cas_fail + cas_ok + loaded + stored +
  cs.cnt.load() + o_val + tup.0.load() + rec.atom.swap(8) + gid.load() +
  par_cnt.load() + cas_cnt.load()
""", b"6106\n", extra_flags=("--threads", "4"))

    # 5. Negative diagnostics: default-readonly mutations, mut-param mismatches, moves, thread-safety
    prefix = """
struct Sub { x: int }
struct Holder { sub: Sub, arr: i64_buf }
enum Option<T> { None, Some(T) }
enum Result<T, E> { Ok(T), Err(E) }
"""
    for desc, body in (
        # let deep readonly
        ("let scalar write", "let x = 1; x = 2"),
        ("let scalar compound write", "let x = 1; x += 1"),
        ("let buf element write", "let b = i64_buf(2); b[0] = 1"),
        ("let buf compound write", "let b = i64_buf(2); b[0] += 1"),
        ("let struct field write", "let c = Sub { x: 1 }; c.x = 2"),
        ("nested let field write", "let c = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; c.sub.x = 2"),
        ("nested let buf index write", "let c = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; c.arr[0] = 2"),
        ("let sub alias write", "let c = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; let s = c.sub; s.x = 2"),
        ("let arr alias write", "let c = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; let a = c.arr; a[0] = 2"),
        ("let Matrix data write", "use math\nlet cm = matrix(1, 1, f64_buf(1)); cm.data[0] = 1.0"),
        ("let record nested write", "let cr = { pos: Sub { x: 1 }, arr: i64_buf(2) }; cr.pos.x = 2"),
        ("let record arr index write", "let cr = { pos: Sub { x: 1 }, arr: i64_buf(2) }; cr.arr[0] = 2"),
        ("let record destructured sub write", "let cr = { pos: Sub { x: 1 }, arr: i64_buf(2) }; let { pos, arr } = cr; pos.x = 2"),
        ("let record destructured arr write", "let cr = { pos: Sub { x: 1 }, arr: i64_buf(2) }; let { pos, arr } = cr; arr[0] = 2"),
        ("let tuple destructured buf write", "let ct = (i64_buf(2), Sub { x: 1 }); let (a, b) = ct; a[0] = 2"),
        ("let tuple destructured struct write", "let ct = (i64_buf(2), Sub { x: 1 }); let (a, b) = ct; b.x = 2"),
        ("let nested tuple destructure write", "let nt = (1, (Sub { x: 1 }, i64_buf(2))); let (_, (s, b)) = nt; b[0] = 3"),
        ("let tuple .1 field write", "let ct = (i64_buf(2), Sub { x: 1 }); let s = ct.1; s.x = 2"),
        ("let enum match payload write", "let co = Option.Some(i64_buf(2)); match co { Some(b) => { b[0] = 1 }, None => {} }"),
        ("let enum match mut payload write", "let co = Option.Some(i64_buf(2)); match co { Some(mut b) => { b[0] = 1 }, None => {} }"),
        ("let enum if let payload write", "let co = Option.Some(i64_buf(2)); if let Some(b) = co { b[0] = 1 }"),
        ("let nested enum match payload write", "let co = Option.Some(Result<Sub, i64_buf>.Ok(Sub { x: 1 })); match co { Some(Ok(s)) => { s.x = 2 }, _ => {} }"),
        ("let array element field write", "let ca = array(2, Sub { x: 1 }); let s = ca[0]; s.x = 2"),
        ("let struct spread escape", "let c = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; Holder { ..c }"),
        ("let struct field into mutable field", "let b = i64_buf(2); Holder { sub: Sub { x: 1 }, arr: b }"),
        ("const generic struct spread escape", "struct GBox<T> { v: T }; let c: readonly GBox<int> = GBox { v: 1 }; GBox { ..c }"),
        ("mut cannot strip readonly from let", "let c = i64_buf(2); mut b = c; b[0] = 1"),
        ("mut var downgrade to readonly rejected", "mut b = i64_buf(2); let c: readonly i64_buf = b; mut x = i64_buf(1); x = c"),
        ("if join readonly write", "let cb = i64_buf(2); mut mb = i64_buf(2); let x = if 1 { cb } else { mb }; x[0] = 1"),

        # Default-readonly params & mut param requirements
        ("scalar param assign without mut", "fn f(x: int) -> int { x = 2; return x }; f(1)"),
        ("buf param mutate without mut", "fn f(b: i64_buf) -> int { b[0] = 1; return 0 }; f(i64_buf(1))"),
        ("untyped param mutate without mut", "fn f(b) -> int { b[0] = 1; return 0 }; f(i64_buf(1))"),
        ("pass let to mut typed param", "fn f(mut b: i64_buf) -> int { return len(b) }; let c = i64_buf(1); f(c)"),
        ("pass let to mut untyped param", "fn f(mut b) -> int { return len(b) }; let c = i64_buf(1); f(c)"),
        ("pass let to mut generic param", "fn f<T>(mut b: T) -> int { return len(b) }; let c = i64_buf(1); f(c)"),
        ("return readonly param as mut return type", "fn bad(c: f64_buf) -> f64_buf { return c }; bad(f64_buf(1))"),
        ("generic expects mutable tuple rejected", "fn f<A, B>(mut p: (A, B)) -> int { return 0 }; let ct = (i64_buf(1), 2); f(ct)"),
        ("generic expects mutable record rejected", "fn f<T>(mut r: { x: T }) -> int { return 0 }; let cr = { x: i64_buf(1) }; f(cr)"),
        ("generic expects mutable enum rejected", "fn f<T>(mut o: Option<T>) -> int { return 0 }; let co = Option.Some(i64_buf(1)); f(co)"),

        # Invalid readonly annotations
        ("invalid readonly int", "let x: readonly int = 1; x"),
        ("invalid readonly str", 'let x: readonly str = "hi"; x'),
        ("invalid readonly readonly", "let x: readonly readonly i64_buf = i64_buf(1); x"),
        ("invalid readonly Task", "async fn g() -> int { return 1 }\nlet t: readonly Task<int> = g(); t"),

        # Auto-move & use-after-move
        ("read after auto-move let", "mut b = i64_buf(2); let ro = b; b[0]"),
        ("write after auto-move let", "mut b = i64_buf(2); let ro = b; b[0] = 1"),
        ("len after auto-move let", "mut b = i64_buf(2); let ro = b; len(b)"),
        ("double auto-move mut", "mut b = i64_buf(2); mut x = b; mut y = b"),
        ("field assign after move struct", "mut s = Sub { x: 1 }; let x = s; s.x = 2"),
        ("use after container struct move", "mut b = i64_buf(2); let h = Holder { sub: Sub { x: 1 }, arr: b }; b[0]"),
        ("use after tuple move", "mut b = i64_buf(2); let t = (b, 1); b[0]"),
        ("use after record move", "mut b = i64_buf(2); let r = { buf: b }; b[0]"),
        ("use after enum move", "mut b = i64_buf(2); let o = Option.Some(b); b[0]"),
        ("use after array move", "mut s = Sub { x: 1 }; let a = array(2, s); s.x"),
        ("use after spread move", "mut h = Holder { sub: Sub { x: 1 }, arr: i64_buf(1) }; let h2 = Holder { ..h }; h.sub.x"),
        ("self-reassign moved mut", "mut b = i64_buf(2); let ro = b; b = b"),
        ("move loop-outer mut in for", "mut b = i64_buf(2); for i in irange(0, 2) { let ro = b }"),
        ("move loop-outer mut in while", "mut b = i64_buf(2); mut i = 0; while i < 1 { mut x = b; i += 1 }"),
        ("use after conditional move in if", "mut b = i64_buf(2); if 1 { let ro = b }; b[0]"),
        ("use after move in one branch of if-else", "mut b = i64_buf(2); if 1 { let ro = b } else { b[0] = 1 }; b[0]"),
        ("use after move in match arm", "mut b = i64_buf(2); let o = Option.Some(1); match o { Some(_) => { let ro = b }, None => { b[0] = 1 } }; b[0]"),

        # Send/Sync concurrency checks
        ("use after move into spawn block", "mut b = i64_buf(2); let t = spawn { b[0] }; b[0]"),
        ("second spawn after move", "mut b = i64_buf(2); let t1 = spawn { b[0] }; let t2 = spawn { b[0] }"),
        ("spawn after move into spawn fn", "fn f(mut b: i64_buf) -> int { return len(b) }; mut b = i64_buf(2); let t = spawn f(b); b[0]"),
        ("use after move into async fn", "async fn f(mut b: i64_buf) -> int { return len(b) }; mut b = i64_buf(2); let t = f(b); b[0]"),
        ("use after move into piped async fn", "async fn f(b: i64_buf) -> int { return len(b) }; mut b = i64_buf(2); let t = b | f; b[0]"),
        ("mutate borrowed mut in par_for rejected", "mut b = i64_buf(2); par_for(0, 2, i => { b[0] = 1 })"),
        ("projection into spawn fn rejected", "fn f(mut b: i64_buf) -> int { return len(b) }; mut h = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; spawn f(h.arr)"),
        ("projection into async fn rejected", "async fn f(mut b: i64_buf) -> int { return len(b) }; mut h = Holder { sub: Sub { x: 1 }, arr: i64_buf(2) }; f(h.arr)"),
        ("spawn >4 captures rejected", "let a = 1; let b = 2; let c = 3; let d = 4; let e = 5; spawn { a + b + c + d + e }"),

        # Removed builtins & syntax + atomic_i64 checks
        ("freeze builtin removed", "mut b = i64_buf(2); freeze(b)"),
        ("move builtin removed", "mut b = i64_buf(2); move(b)"),
        ("const var decl removed", "const x = 1"),
        ("const struct removed", "const struct P { x: int }"),
        ("readonly var decl rejected", "readonly x = 1"),
        ("readonly atomic_i64 rejected", "let a: readonly atomic_i64 = atomic_i64(0); a"),
        ("index atomic_i64 rejected", "let a = atomic_i64(0); a[0]"),
        ("index assign atomic_i64 rejected", "let a = atomic_i64(0); a[0] = 1"),
        ("atomic_i64 float init rejected", "atomic_i64(1.5)"),
        ("atomic add float rejected", "let a = atomic_i64(0); a.add(1.5)"),
        ("atomic_load int rejected", "atomic_load(42)"),
        ("atomic_cas float rejected", "let a = atomic_i64(0); atomic_cas(a, 0, 1.5)"),
        ("atomic store non-int rejected", "let a = atomic_i64(0); a.store(a)"),

        # Mutating non-IO builtins with let buffers
        ("buf_fill let dst", "let b = i64_buf(2); buf_fill(b, 1)"),
        ("buf_copy let dst", "let cd = i64_buf(2); buf_copy(cd, 0, i64_buf(2), 0, 2)"),
        ("f64_matmul let out", "let co = f64_buf(4); f64_matmul(f64_buf(4), f64_buf(4), co, 2, 2, 2)"),
        ("u8_write_str let dst", 'let ub = u8_buf(8); u8_write_str(ub, 0, "hi")'),
        ("u8_write_int let dst", "let ub = u8_buf(8); u8_write_int(ub, 0, 42)"),
        ("u8_gram_add let keys", "let cb = i64_buf(8); u8_gram_add(u8_buf(8), 0, 4, 2, 0, cb, i64_buf(8), i64_buf(24))"),
        ("u8_gram_add let counts", "let cb = i64_buf(8); u8_gram_add(u8_buf(8), 0, 4, 2, 0, i64_buf(8), cb, i64_buf(24))"),
        ("u8_gram_add let state", "let cb = i64_buf(24); u8_gram_add(u8_buf(8), 0, 4, 2, 0, i64_buf(8), i64_buf(8), cb)"),
        ("buf_gather let dst", "let cd = i64_buf(2); buf_gather(cd, i64_buf(4), i64_buf(2), 2)"),
        ("buf_gather2 let dst", "let cd = i64_buf(2); buf_gather2(cd, i64_buf(4), i64_buf(2), i64_buf(2), 2)"),
        ("buf_gather_join3 let dst0", "let cd = i64_buf(2); buf_gather_join3(cd, i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2))"),
        ("buf_gather_join3 let dst1", "let cd = i64_buf(2); buf_gather_join3(i64_buf(2), cd, i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2))"),
        ("buf_gather_join3 let dst2", "let cd = i64_buf(2); buf_gather_join3(i64_buf(2), i64_buf(2), cd, i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2), i64_buf(2))"),
        ("f64_filter_gt let out_idx", "let co = i64_buf(4); f64_filter_gt(f64_buf(4), 0.0, co)"),
        ("f64_scatter_add let dst", "let cd = f64_buf(4); f64_scatter_add(cd, i64_buf(2), f64_buf(2), 2)"),
        ("collect_into let dst", "let cd = i64_buf(4); range_iter(0, 4) | collect_into(cd)"),
        ("readonly slice write rejected", "let ro = f64_buf[1.0, 2.0, 3.0]; mut s = ro[0..2]; s[0] = 9.0"),
        ("readonly from-end slice write rejected", "let ro = i64_buf[1, 2, 3, 4]; mut s = ro[1..^1]; s[0] = 9"),
        ("readonly rev slice write rejected", "let ro = i64_buf[1, 2, 3, 4]; mut s = ro[(..).rev()]; s[0] = 9"),
        ("readonly array slice write rejected", "mut a = array(3, 1); let ra = a; mut s = ra[1..^1]; s[0] = 9"),
        ("readonly u8_as_f32 write rejected", "let ro = u8_buf(8); mut fv = u8_as_f32(ro, 0, 2); fv[0] = 1.0"),
        ("readonly f32_buf matvec out rejected", "let ro = f32_buf[1.0, 2.0]; let x = f32_buf[1.0, 1.0]; f32_matvec(ro, x, ro, 1, 2)"),
        ("readonly f32_buf q8 out rejected", "let w = u8_buf(34); let x = f32_buf(32); let ro = f32_buf(1); q8_0_matvec(w, x, ro, 1, 32)"),
        ("readonly f32_buf q4 out rejected", "let w = u8_buf(18); let x = f32_buf(32); let ro = f32_buf(1); q4_0_matvec(w, x, ro, 1, 32)"),
        ("readonly f32_buf rms out rejected", "let x = f32_buf[1.0, 1.0]; f32_rms_norm(x, x, 0.0, x)"),
        ("readonly f32_buf softmax out rejected", "let x = f32_buf[1.0, 1.0]; f32_softmax(x, x)"),
        ("readonly f32_buf swiglu out rejected", "let x = f32_buf[1.0, 1.0]; f32_swiglu(x, x, x)"),
        ("readonly f32_buf axpy dst rejected", "let x = f32_buf[1.0, 1.0]; f32_axpy(x, x, 1.0)"),
        ("readonly f32_buf rope x rejected", "let x = f32_buf[1.0, 1.0, 1.0, 1.0]; f32_rope(x, 1, 4, 0, 10000.0, 0)"),
        ("readonly f32_buf write rejected", "let ro = f32_buf[1.0, 2.0]; ro[0] = 3.0"),
        ("buf_fill let f32_buf", "let ro = f32_buf[1.0, 2.0]; buf_fill(ro, 1.0)"),
        ("f32_matmul let out", "let ro = f32_buf[1.0, 2.0]; f32_matmul(ro, ro, ro, 1, 1, 1)"),
        ("float bitwise |= rejected", "mut x = 1.0; x |= 1"),
        ("float ~ rejected", "~1.5"),
    ):
        must_fail(prefix + body + "\n0", desc, io_mode=False)

    # 6. Negative --io builtins with let destination buffers
    for desc, body in (
        ("io_read let dst", "let c = u8_buf(8); io_read(0, c, 0, 8)"),
        ("io_pread let dst", "let c = u8_buf(8); io_pread(0, c, 0, 8, 0)"),
        ("io_net_read let dst", "let c = u8_buf(8); io_net_read(0, c, 0, 8, 1)"),
        ("io_quic_read let dst", "let c = u8_buf(8); io_quic_read(0, c, 0, 8, 1)"),
        ("io_tls_step let buf", "let c = u8_buf(8); io_tls_step(0, 1, c, 0, 8)"),
        ("io_tls_net let buf", "let c = u8_buf(8); io_tls_net(0, 1, c, 0, 8, 1)"),
        ("io_random let dst", "let c = u8_buf(8); io_random(c, 0, 8)"),
        ("io_poll let dst", "let c = u8_buf(8); io_poll(c, 1, 0)"),
        ("io_sha256 let dst", "let c = u8_buf(32); io_sha256(u8_buf(4), 0, 4, c)"),
        ("io_hmac256 let dst", "let c = u8_buf(32); io_hmac256(u8_buf(4), 4, u8_buf(4), 4, c)"),
        ("io_aead let dst", "let c = u8_buf(32); io_aead(0, u8_buf(32), u8_buf(12), u8_buf(0), u8_buf(4), 0, 4, c)"),
        ("io_zstd let dst", "let c = u8_buf(32); io_zstd(1, u8_buf(8), 0, 8, c)"),
        ("io_gzip let dst", "let c = u8_buf(32); io_gzip(1, u8_buf(8), 0, 8, c)"),
        ("io_tokens let dst", "let c = i64_buf(16); io_tokens(u8_buf(4), 4, c)"),
        ("io_mask64 let dst", "let c = i64_buf(4); io_mask64(i64_buf(4), 0, 4, 0, 1, c)"),
        ("io_compact64 let dst", "let c = i64_buf(4); io_compact64(i64_buf(4), 0, 4, i64_buf(1), c)"),
        ("io_ramp64 let dst", "let c = i64_buf(4); io_ramp64(c, 0, 4, 0, 1, 0)"),
        ("io_format let dst", "let c = u8_buf(16); io_format(c, 0, 1.5)"),
        ("io_short32 let dst", "let c = u8_buf(16); io_short32(c, 0, 1.5)"),
        ("io_shortest let dst", "let c = u8_buf(32); io_shortest(c, 0, 1.5)"),
        ("io_concat8 let dst", "let c = u8_buf(16); io_concat8(c, 0, u8_buf(8), i64_buf(2))"),
        ("io_gather8 let dst5", "let c = u8_buf(16); io_gather8(u8_buf(8), i64_buf(4), i64_buf(2), 0, 1, c, i64_buf(2), i64_buf(2))"),
        ("io_gather8 let dst6", "let c = i64_buf(2); io_gather8(u8_buf(8), i64_buf(4), i64_buf(2), 0, 1, u8_buf(16), c, i64_buf(2))"),
        ("io_gather8 let dst7", "let c = i64_buf(2); io_gather8(u8_buf(8), i64_buf(4), i64_buf(2), 0, 1, u8_buf(16), i64_buf(2), c)"),
        ("io_top64 let ids", "let c = i64_buf(4); io_top64(f64_buf(4), u8_buf(4), 4, c, f64_buf(4), 2)"),
        ("io_top64 let sel", "let c = f64_buf(4); io_top64(f64_buf(4), u8_buf(4), 4, i64_buf(4), c, 2)"),
        ("io_matvec8 let out", "let c = f64_buf(4); io_matvec8(u8_buf(4), 0, u8_buf(16), 4, 2, 4, f64_buf(2), c)"),
        ("io_unit8 let out", "let c = u8_buf(8); io_unit8(u8_buf(16), 0, c, 0, 4)"),
        ("io_pack_i8 let out", "let c = u8_buf(8); io_pack_i8(u8_buf(16), 0, c, 0, 4)"),
        ("io_normalize32 let out", "let c = u8_buf(16); io_normalize32(f64_buf(4), c, 0, 4)"),
        ("io_ip_bytes let dst", 'let c = u8_buf(16); io_ip_bytes("127.0.0.1", c)'),
        ("io_listdir let dst", 'let c = u8_buf(64); io_listdir(".", c)'),
        ("io_mmap returns readonly u8_buf", 'mut m = io_mmap("README.md"); m[0] = 1'),
    ):
        must_fail(body + "\n0", desc, io_mode=True)

print("Rust-style let/mut, auto-move, Send/Sync, and atomic_i64 (JIT, AOT, --io, --threads 4) and 130 negative diagnostics passed")
