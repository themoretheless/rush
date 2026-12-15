"""Tests for stack traces (`panic`), compile-time reflection (`type_name`, `size_of`, `field_count`, `field_name`), and `--inspect-json`."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

build = Path(sys.argv[1]).resolve()
compiler = build / "rush-asm"


def run_jit_and_aot(work_dir: Path, name: str, src: str, expected: bytes):
    src_path = work_dir / f"{name}.r"
    src_path.write_text(src)

    chk = subprocess.run([compiler, "--check", src_path], capture_output=True, timeout=15)
    assert chk.returncode == 0, (name, "check", chk.stderr)

    jit = subprocess.run([compiler, src_path], capture_output=True, timeout=15)
    assert jit.returncode == 0 and jit.stdout == expected, (name, "jit", jit)

    asm_path = work_dir / f"{name}.s"
    exe_path = work_dir / f"{name}_aot"
    emit = subprocess.run([compiler, "--emit-asm", src_path], capture_output=True, timeout=15)
    assert emit.returncode == 0, (name, "emit-asm", emit.stderr)
    asm_path.write_bytes(emit.stdout)
    subprocess.run(
        [
            "clang",
            "-arch",
            "arm64",
            "-Wl,-dead_strip",
            asm_path,
            build / "obj/aot_main.o",
            build / "librush_asm.a",
            "-o",
            exe_path,
        ],
        check=True,
        timeout=15,
    )
    aot = subprocess.run([exe_path], capture_output=True, timeout=15)
    assert aot.returncode == 0 and aot.stdout == expected, (name, "aot", aot)


with tempfile.TemporaryDirectory() as td:
    tmp = Path(td)

    # 1. panic(msg) stack trace unwinding across nested functions (main -> outer -> inner)
    panic_src = """fn inner(x: int) -> int {
  if x > 0 {
    panic("boom")
  }
  return x
}

fn outer(x: int) -> int {
  return inner(x) + 1
}

outer(1)
"""
    p_panic = subprocess.run([compiler, "-e", panic_src], capture_output=True, text=True, timeout=10)
    assert p_panic.returncode != 0, p_panic
    err = p_panic.stderr
    assert "panic: boom\n" in err, err
    idx_inner = err.find("at inner (line 1)")
    idx_outer = err.find("at outer (line 8)")
    idx_main = err.find("at <main> (line 1)")
    assert 0 <= err.find("panic: boom") < idx_inner < idx_outer < idx_main, (err, idx_inner, idx_outer, idx_main)

    # 1b. panic(msg) structured JSON stack trace in --ai and --error-format json modes
    for flag_set in (("--ai",), ("--error-format", "json")):
        p_ai_panic = subprocess.run([compiler, *flag_set, "-e", panic_src], capture_output=True, text=True, timeout=10)
        assert p_ai_panic.returncode != 0, p_ai_panic
        lines = [ln for ln in p_ai_panic.stderr.strip().splitlines() if ln.strip()]
        assert len(lines) == 1, (flag_set, p_ai_panic.stderr)
        pobj = json.loads(lines[0])
        assert pobj["severity"] == "panic", pobj
        assert pobj["message"] == "boom", pobj
        assert pobj["frames"] == [
            {"fn": "inner", "line": 1},
            {"fn": "outer", "line": 8},
            {"fn": "<main>", "line": 1},
        ], pobj

    # 2. Compile-time reflection: type_name, size_of<T>, field_count<T>, field_name<T>(i) (JIT + AOT)
    run_jit_and_aot(
        tmp,
        "reflect_all",
        """
struct User { id: int, score: float, tag: str }
struct Pair { a: int, b: int }

let xi = 42
let xf = 3.5
let xs = "ok"
mut mb = i64_buf(4)
let rb = i64_buf(2)
mut mu = User { id: 1, score: 2.5, tag: "hi" }
let ru = User { id: 2, score: 3.5, tag: "yo" }

mut b = u8_buf(64)
mut ok = 1
if str_hash(type_name(xi)) != str_hash("int") || u8_write_str(b, 0, type_name(xi)) != 3 || !u8_eq(b, 0, 3, "int") { ok = 0 }
if str_hash(type_name(xf)) != str_hash("float") { ok = 0 }
if str_hash(type_name(xs)) != str_hash("str") { ok = 0 }
if str_hash(type_name(mb)) != str_hash("i64_buf") { ok = 0 }
if str_hash(type_name(rb)) != str_hash("readonly i64_buf") { ok = 0 }
if str_hash(type_name(mu)) != str_hash("User") { ok = 0 }
if str_hash(type_name(ru)) != str_hash("readonly User") { ok = 0 }

if size_of<int>() != 8 || size_of<float>() != 8 || size_of<i64_buf>() != 8 { ok = 0 }
if size_of<User>() != 24 || size_of<Pair>() != 16 { ok = 0 }
if field_count<int>() != 0 || field_count<User>() != 3 || field_count<Pair>() != 2 { ok = 0 }
if str_hash(field_name<User>(0)) != str_hash("id") || str_hash(field_name<User>(1)) != str_hash("score") || str_hash(field_name<User>(2)) != str_hash("tag") { ok = 0 }
if str_hash(field_name<Pair>(0)) != str_hash("a") || str_hash(field_name<Pair>(1)) != str_hash("b") { ok = 0 }

ok + size_of<User>() + field_count<User>()
""",
        b"28\n",
    )

    # 3. --inspect-json module reflection output for AI tools
    inspect_src = """struct Metric { name: str, count: int, total_ns: float }

fn compute(n: int) -> int {
  return n * 2
}

async fn fetch_async(x: int) -> int {
  return x + 1
}

let m = Metric { name: "cpu", count: 1, total_ns: 10.0 }
compute(m.count) + fetch_async(1)
"""
    p_insp = subprocess.run([compiler, "--inspect-json", "-e", inspect_src], capture_output=True, text=True, timeout=10)
    assert p_insp.returncode == 0, (p_insp.returncode, p_insp.stderr, p_insp.stdout)
    data = json.loads(p_insp.stdout.strip())
    assert data["structs"] == [{"name": "Metric", "fields": ["name", "count", "total_ns"]}], data
    assert data["functions"] == [
        {"name": "compute", "async": False},
        {"name": "fetch_async", "async": True},
    ], data

print("stack trace (panic + x29 symtab), reflection (type_name/size_of/field_count/field_name), and --inspect-json passed")
