"""Tests for parallel disjoint buffer writes (`par_chunks_mut`) and `Mutex<T>` (`mutex` / `.lock`)."""
from pathlib import Path
import subprocess
import sys
import tempfile

build = Path(sys.argv[1]).resolve()
compiler = build / "rush-asm"


def run_jit_and_aot(work_dir: Path, name: str, src: str, expected: bytes, extra_flags=()):
    src_path = work_dir / f"{name}.r"
    src_path.write_text(src)

    chk = subprocess.run([compiler, *extra_flags, "--check", src_path], capture_output=True, timeout=15)
    assert chk.returncode == 0, (name, "check", chk.stderr)

    jit = subprocess.run([compiler, *extra_flags, src_path], capture_output=True, timeout=30)
    assert jit.returncode == 0 and jit.stdout == expected, (name, "jit", jit)

    asm_path = work_dir / f"{name}.s"
    exe_path = work_dir / f"{name}_aot"
    emit = subprocess.run([compiler, *extra_flags, "--emit-asm", src_path], capture_output=True, timeout=15)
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
    aot = subprocess.run([exe_path], capture_output=True, timeout=30)
    assert aot.returncode == 0 and aot.stdout == expected, (name, "aot", aot)


def must_fail(src: str, desc: str):
    for mode in ("--check", "--emit-asm"):
        p = subprocess.run([compiler, mode, "-e", src], capture_output=True, timeout=15)
        assert p.returncode != 0, f"expected compile failure ({mode}) for {desc}, got rc=0"


with tempfile.TemporaryDirectory() as td:
    tmp = Path(td)

    # 1. Positive JIT+AOT (--threads 4): par_chunks_mut on i64_buf, f64_buf, u8_buf with non-multiple chunk sizes
    run_jit_and_aot(
        tmp,
        "par_chunks_mut_all",
        """
mut ib = i64_buf(10)
mut i = 0
while i < 10 { ib[i] = i; i += 1 }
let scale = 2
par_chunks_mut(ib, 3, chunk => {
  mut k = 0
  while k < len(chunk) {
    chunk[k] = (chunk[k] + 10) * scale
    k += 1
  }
})
ib[0] += 1

mut isum = 0
i = 0
while i < 10 { isum += ib[i]; i += 1 }

mut fb = f64_buf(7)
i = 0
while i < 7 { fb[i] = 1.0; i += 1 }
par_chunks_mut(fb, 2, chunk => {
  mut k = 0
  while k < len(chunk) {
    chunk[k] *= 3.5
    k += 1
  }
})
mut fsum = 0.0
i = 0
while i < 7 { fsum += fb[i]; i += 1 }

mut ub = u8_buf(5)
i = 0
while i < 5 { ub[i] = i + 1; i += 1 }
par_chunks_mut(ub, 2, chunk => {
  mut k = 0
  while k < len(chunk) {
    chunk[k] += 10
    k += 1
  }
})
mut usum = 0
i = 0
while i < 5 { usum += ub[i]; i += 1 }

isum + int(fsum * 2.0) + usum
""",
        b"405\n",
        extra_flags=("--threads", "4"),
    )

    # 2. Positive JIT+AOT (--threads 4): mutex(i64_buf) and mutex(int) shared across spawn & par_for
    run_jit_and_aot(
        tmp,
        "mutex_shared_writers",
        """
mut data = i64_buf(2)
data[0] = 0
data[1] = 0
let m = mutex(data)

let t1 = spawn {
  mut i = 0
  while i < 100 { m.lock(d => { d[0] += 1; d[1] += 2; 0 }); i += 1 }
  1
}
let t2 = spawn {
  mut i = 0
  while i < 100 { m.lock(d => { d[0] += 1; d[1] += 2; 0 }); i += 1 }
  1
}
let t3 = spawn {
  mut i = 0
  while i < 100 { m.lock(d => { d[0] += 1; d[1] += 2; 0 }); i += 1 }
  1
}
let t4 = spawn {
  mut i = 0
  while i < 100 { m.lock(d => { d[0] += 1; d[1] += 2; 0 }); i += 1 }
  1
}
let wait_spawns = (t1 + t2 + t3 + t4) - 4

par_for(0, 200, i => {
  m.lock(d => {
    d[0] += 1
    d[1] += 1
    0
  })
})

let mc = mutex(10)
par_for(0, 50, i => {
  mc.lock(n => {
    n += 2
    n
  })
})

m.lock(d => d[0] + d[1]) + mc.lock(n => n) + wait_spawns
""",
        b"1710\n",
        extra_flags=("--threads", "4"),
    )

    # 3. Negative compile-time checks
    neg_cases = [
        (
            "par_chunks_mut on let readonly buffer rejected",
            "let b = i64_buf(4); par_chunks_mut(b, 2, c => { c[0] = 1 })",
        ),
        (
            "par_chunks_mut capturing outer split buffer rejected",
            "mut b = i64_buf(4); par_chunks_mut(b, 2, c => { c[0] = b[0] })",
        ),
        (
            "use after move into mutex rejected",
            "mut data = i64_buf(4); let m = mutex(data); data[0]",
        ),
        (
            "returning buffer out of mutex.lock rejected",
            "mut data = i64_buf(4); let m = mutex(data); let leak = m.lock(d => d); len(leak)",
        ),
        (
            "escaping lock buffer via outer mut assignment rejected",
            "mut out = i64_buf(1); mut data = i64_buf(4); let m = mutex(data); m.lock(d => { out = d; 0 }); len(out)",
        ),
    ]
    for desc, src in neg_cases:
        must_fail(src, desc)

print(f"par_chunks_mut & Mutex<T> tests passed: 2 JIT+AOT (--threads 4) suites and {len(neg_cases)} compile-time rejections")
