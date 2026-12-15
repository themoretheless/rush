"""Tests for Anonymous Structural Records and Record Destructuring (JIT, AOT, --check)."""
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

    # 1. Record literals, field read/write, functions, destructuring (records & named structs)
    run_jit_and_aot(tmp, "basic_records", """
struct Pt { x: int, y: float }

fn make_user(n: str, a: int) -> { name: str, age: int } {
  return { name: n, age: a }
}

mut u = make_user("Alex", 25)
u.age = 26
let { name, age } = u
let u2 = make_user("Alex", 25)
let { name: alias_n, age: _ } = u2
let p = Pt { x: 10, y: 2.5 }
let { x, y } = p
let nested = { pos: { x: 3, y: 4 }, score: 1.5 }
let { pos, score } = nested
len(name) + len(alias_n) + age + x + int(y * 2.0) + pos.x + pos.y + int(score * 2.0)
""", b"59\n")

    # 2. Records with generics, DU, if let, and spawn auto-await
    run_jit_and_aot(tmp, "record_du_generics", """
enum Option<T> { None, Some(T) }

fn get_x<T>(r: { x: T, y: int }) -> T {
  let { x, y: _ } = r
  return x
}

async fn async_rec(v: int) -> { x: int, y: int } {
  return { x: v, y: v + 1 }
}

let gx = get_x({ x: 15, y: 9 })
let opt = Option.Some({ code: 200, body: "ok" })
let code = if let Some(res) = opt { res.code } else { 0 }
let { x, y } = spawn async_rec(10)
gx + code + x + y
""", b"236\n", extra_flags=("--threads", "2"))

    # 3. Compile-time --check diagnostics
    must_fail('let u = { name: "A", age: 1 }\nu.missing', "missing field on record")
    must_fail("let u = { a: 1, a: 2 }\n0", "duplicate field in record literal")
    must_fail("let { z } = { a: 1 }\n0", "destructuring missing field on record")
    must_fail("let { a } = 42\n0", "destructuring non-record")

print("Anonymous structural records (JIT, AOT, generics, DU, spawn) and 4 diagnostics passed")
