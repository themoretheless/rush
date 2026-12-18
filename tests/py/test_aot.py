"""The assembler-only compiler output must be deterministic and relocatable."""
from pathlib import Path
import subprocess
import sys
import tempfile

build = Path(sys.argv[1]).resolve()
compiler = build / "rush"

def invoke(args):
    return subprocess.run(args, capture_output=True, timeout=15)

def compare(root, program, result, *args, status=False, extra_flags=()):
    src, asm, exe = root / "script.r", root / "out.s", root / "application"
    src.write_text(program)
    flags = ["--io", "--status"] if status else ["--io"]
    flags.extend(extra_flags)
    command = [compiler, *flags, "--emit-asm", src]
    first = invoke(command)
    assert first.returncode == 0 and first.stdout.startswith(b".text"), first.stderr
    assert not (root / "created").exists(), "emission executed user code"
    assert first.stdout == invoke(command).stdout, "non-reproducible relocation"
    assert b".space" not in first.stdout
    asm.write_bytes(first.stdout)
    subprocess.run(["clang", "-arch", "arm64", "-Wl,-dead_strip", asm,
                    build / "obj/aot_main.o", build / "librush_asm.a", "-o", exe],
                   check=True, timeout=15)
    for cmd in ([compiler, *flags, src, "--"], [exe]):
        p = invoke([*cmd, *args])
        if status:
            assert (p.returncode, p.stdout) == result, (p, result)
        else:
            assert p.returncode == 0 and p.stdout == (str(result) + "\n").encode(), (p, result)
        (root / "created").unlink(missing_ok=True)

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    compare(root, "7*6", 42)
    compare(root, "fn f(n) {return n*2.5}; f(2.5)", 6.25)
    compare(root, "fn f(n) {if n<=1 {return n};return f(n-2)+f(n-1)};f(30)", 832040)
    compare(root, "async fn square(x) {return x*x}; let t=spawn {7}; await square(12) + await t", 151)
    compare(root, "fn f(x) {let t=spawn {3};return x+await t}; f(26)", 29)
    compare(root, "range_iter(0,10000) | map(x => 2*x+1) | par_sum()", 100000000)
    compare(root, """mut b=u8_buf(64)
let fd=io_open(io_arg(0),2)
if fd>=0 {io_close(fd)}
let n=u8_write_str(b,0,"ёж %x; .globl _main")
io_write(1,b,0,n)
io_argc()+12""", (14, "ёж %x; .globl _main".encode()), root/"created", "--io", status=True)
    compare(root, "-1", (1,b""), status=True)
    compare(root, """mut b=u8_buf(16)
io_ip_bytes("::1",b)==16 && b[15]==1 && io_ip_bytes("127.0.0.5",b)==4 && b[3]==5 &&
io_ip_bytes("127.0.0.1",u8_buf(4)) == -22 && io_ip_bytes("host",b)== -22""", 1)
    for path in ["scatter_checks.r","template_checks.r","gather_checks.r","vector_checks.r"]:
        compare(root, (Path(__file__).resolve().parents[1] / "rush" / path).read_text(), 1337)
    # Nested specialization expands at its first call. Force both a
    # forward short circuit and forward/backward loop branches beyond 1 MiB.
    wide = ("fn wide(n) {mut total=0\nif n {for j in irange(0,n) {\n"
            + "total+=1\n"*50000 + "}}\nreturn total}\n"
            + "fn run(n) {return n || wide(0)}\nrun(1)+wide(0)+wide(2)")
    compare(root, wide, 100001)
    compare(root, """
mut x = 0b1010
x |= 0b0101
x ^= 0b0011
x <<= 2
x >>= 1
let s = "ru" + "sh"
mut b = i64_buf[10, 20, 30, 40]
mut sl = b[1..=2]
sl[0] = 99
mut acc = 0
loop {
  acc += 1
  if acc == 3 { break }
}
for k in 1..=3 { acc += k }
if s == "rush" && s != "no" && ~0 == -1 { acc + x + b[1] } else { 0 }
""", (3 + 6) + 24 + 99)
    compare(root, """
let a = f32_buf[1.0, 2.0, 3.0, 4.0]
mut ffill = f32_buf(4)
buf_fill(ffill, 0.5)
let d = f32_dot(a, ffill[..])
mut out = f32_buf(4)
let ok = f32_matmul(a, ffill, out, 2, 2, 2)
let sl = out[1..3]
if ok == 1 { int(d + sl[0] + sl[1]) } else { 0 }
""", 5 + 5)
    compare(root, """
assert(2 + 2 == 4)
assert(1, "should pass")
assert_eq(10 + 5, 15)
assert_eq(1.5 * 2.0, 3.0)
assert_eq(3, 3.0)
assert_eq("a" + "b", "ab")
dbg(2 + 3) * 10 + int(dbg(1.5)) + len(dbg("ok")) + len(dbg(f32_buf[1.0, 2.0]))
""", 50 + 1 + 2 + 2)
    compare(root, """
testable use math
testable Secret
struct Secret { pub x: int }
impl Secret {
  priv fn hidden(self) -> int { return self.x + 10 }
  pub(test) fn for_test(self) -> int { return self.hidden() + 1 }
}
let s = Secret { x: 5 }
mut q = pipe_queue(4, 0)
let q2 = PipeQueue { ..q, head: 3 }
s.hidden() + s.for_test() + q2.head + q2.cap
""", 15 + 16 + 3 + 4, extra_flags=("--test",))
    compare(root, """
fn scale(x: int, k: int = 3, bias: int = 2) -> int { return x * k + bias }
async fn bump(x: int, d: int = 5) -> int { return x + d }
struct Box { pub v: int }
impl Box { fn get(self, d: int = 10) -> int { return self.v + d } }
let b = Box { v: 4 }
scale(5) + scale(5, 2) + (10 | scale) + await bump(7) + b.get() + b.get(1)
""", 17 + 12 + 32 + 12 + 14 + 5)
    compare(root, """
let r: Range = (0..10).step(2).rev()
mut ib = i64_buf[10, 20, 30, 40, 50]
let sub = ib[1..^1]
let rev_b = ib[(..).rev()]
let s = "abcdef"
let sr = s[(..).rev()]
mut arr = array(3, 5)
arr[1] = 10
arr[2] = 15
let ra = arr[(..).rev()]
let psum = (0..20).rev() | filter(x => x % 2 == 0) | par_sum()
let m = match r.start {
  ..0 => 0,
  0..8 => 1,
  8 => 100,
  _ => 2,
}
assert_eq(sr, "fedcba")
assert_eq(dbg(r).len(), 5)
r.contains(4) + sub[0] + rev_b[0] + ra[0] + psum + m
""", 1 + 20 + 50 + 15 + 90 + 100)
    compare(root, """
mut raw = u8_buf(32 * 34)
u8_put_le(raw, 0, 2, 0x3C00)
for j in 0..32 { raw[2 + j] = 1 }
mut x = f32_buf(32)
buf_fill(x, 1.0)
mut qo = f32_buf(1)
assert_eq(q8_0_matvec(raw, x, qo, 1, 32), 1)
mut q4 = u8_buf(18)
u8_put_le(q4, 0, 2, 0x3C00)
for j in 0..16 { q4[2 + j] = 0x99 }
mut q4o = f32_buf(1)
assert_eq(q4_0_matvec(q4, x, q4o, 1, 32), 1)
mut rbuf = u8_buf(16)
mut fv = u8_as_f32(rbuf, 0, 4)
fv[0] = 2.0; fv[1] = 2.0; fv[2] = 2.0; fv[3] = 2.0
mut mv_o = f32_buf(1)
assert_eq(f32_matvec(fv, fv, mv_o, 1, 4), 1)
mut rn = f32_buf(4)
assert_eq(f32_rms_norm(fv, fv, 0.0, rn), 1)
mut sm = f32_buf[0.0, 0.0]
assert_eq(f32_softmax(sm, sm), 1)
mut sw = f32_buf(2)
assert_eq(f32_swiglu(sm, sm, sw), 1)
assert_eq(f32_axpy(rn, fv, 0.5), 1)
assert_eq(f32_rope(rn, 1, 4, 0, 10000.0, 0), 1)
int(qo[0]) + int(q4o[0]) + int(mv_o[0]) + int(rn[0]) + int(sm[0] * 10.0)
""", 32 + 32 + 16 + 3 + 5)
    # Exercise both halves of the specialization key beyond a byte and
    # beyond the old definition table capacity. Wrong field offsets fail.
    structs = "".join(f"struct S{i} {{x:int}}\n" for i in range(300))
    funcs = "".join(f"fn q{i}(x) {{return x+{i}}}\n" for i in range(2100))
    compare(root, structs + funcs + """
struct Big { padding: int, x: int }
fn read(a,b,c,d,e,f,g,h) {return a.x + h[1].x}
let s = S299{x:11}
let t = Big{padding:101,x:22}
let sa = array(3,S299{x:11})
let ta = array(2,Big{padding:101,x:22})
q2099(read(s,0,0,0,0,0,0,sa)+read(t,0,0,0,0,0,0,sa)+read(s,0,0,0,0,0,0,ta))""", 2187)
    for code in ('io_argc()', 'let bad = '):
        (root/"bad.r").write_text(code)
        p = invoke([compiler,"--emit-asm",root/"bad.r"])
        assert p.returncode and not p.stdout, p
print("AOT deterministic emission, linker relocation, I/O, specialization and parallel calls ok")
