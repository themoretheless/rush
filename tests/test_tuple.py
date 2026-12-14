"""Tests for Tuples and Tuple Destructuring in JIT, AOT, and --check diagnostics."""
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


def must_fail(src: str, desc: str):
    p = subprocess.run([compiler, "--check", "-e", src], capture_output=True, timeout=10)
    assert p.returncode != 0, f"expected compile failure for {desc}, got rc=0: {src}"


with tempfile.TemporaryDirectory() as td:
    tmp = Path(td)

    # 1. Tuple literals, indexing .0/.1/.2, function return & destructuring
    run_jit_and_aot(tmp, "basic_tuples", """
fn bounds(a: int, b: int) -> (int, int) {
  if a < b { (a, b) } else { (b, a) }
}

let p = (10, "ok", 2.5)
let (lo, hi) = bounds(9, 3)
let (x, _, f) = p
let (a, (b, c)) = (1, (2.5, 4))
lo * 100 + hi + x + len(p.1) + int(f * 2.0) + a + int(b * 2.0) + c
""", b"336\n")

    # 2. Tuples with generics, DU (Rect((float, float))), if let & spawn auto-await
    run_jit_and_aot(tmp, "tuple_du_generics", """
enum Option<T> { None, Some(T) }
enum Shape { Point, Rect((float, float)) }

fn swap<A, B>(p: (A, B)) -> (B, A) {
  let (a, b) = p
  return (b, a)
}

fn area(s: Shape) -> float {
  match s {
    Shape.Point => 0.0,
    Rect((w, h)) => w * h,
  }
}

async fn async_pair(x: int) -> (int, int) {
  return (x, x * 10)
}

let swapped = swap((7, "abc"))
let r = Option.Some((10, 20))
let s1 = if let Some((a, b)) = r { a + b } else { 0 }
let (ax, ay) = spawn async_pair(4)
int(area(Shape.Rect((3.5, 2.0)))) + swapped.1 + len(swapped.0) + s1 + ax + ay
""", b"91\n", extra_flags=("--threads", "2"))

    # 3. Compile-time --check diagnostics
    must_fail("let p = (1, 2)\np.2", "tuple index out of bounds")
    must_fail("let p = (1, 2)\np.x", "named field access on tuple")
    must_fail("let (a, b, c) = (1, 2)\n0", "destructure arity too many")
    must_fail("let (a, b) = (1, 2, 3)\n0", "destructure arity too few")
    must_fail("let (a, b) = 42\n0", "destructure non-tuple")
    must_fail("let (a, (b, c)) = (1, 2)\n0", "nested destructure on non-tuple")

print("Tuples and tuple destructuring (JIT, AOT, generics, DU, spawn) and 6 diagnostics passed")
