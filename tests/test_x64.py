#!/usr/bin/env python3
"""Tests for the unified `rush-asm --target=x86_64` cross-target codegen."""
import os
import subprocess
import sys
import tempfile

BUILD_DIR = sys.argv[1] if len(sys.argv) > 1 else "build"
RUSH = os.path.join(BUILD_DIR, "rush-asm")

DRIVER_C = r"""
#include <stdio.h>
#include <stdint.h>
extern int64_t rush_entry(void);
int main(void) {
    printf("%lld\n", (long long)rush_entry());
    return 0;
}
"""


def compile_and_run_x64(code: str, check_arch: bool = False):
    p = subprocess.run([RUSH, "--target=x86_64", "--emit-asm", "-e", code], capture_output=True, text=True)
    if p.returncode != 0:
        return p.returncode, "", p.stderr.strip()
    asm_src = p.stdout
    with tempfile.TemporaryDirectory() as td:
        s_path = os.path.join(td, "prog.s")
        c_path = os.path.join(td, "driver.c")
        exe_path = os.path.join(td, "prog_x64")
        with open(s_path, "w") as f:
            f.write(asm_src)
        with open(c_path, "w") as f:
            f.write(DRIVER_C)
        cc = subprocess.run(["clang", "-arch", "x86_64", s_path, c_path, "-o", exe_path], capture_output=True, text=True)
        assert cc.returncode == 0, f"clang -arch x86_64 failed:\n{cc.stderr}\nASM:\n{asm_src}"
        if check_arch:
            fi = subprocess.run(["file", exe_path], capture_output=True, text=True)
            assert "x86_64" in fi.stdout, fi.stdout
        run = subprocess.run([exe_path], capture_output=True, text=True)
        return run.returncode, run.stdout.strip(), run.stderr.strip()


def test_unified_x64_target():
    # 1. Arithmetic, let/mut, compound assign + Mach-O x86_64 verification
    rc, out, err = compile_and_run_x64("let a = 10; mut b = 5; b += a * 3; b -= 4; b", check_arch=True)
    assert rc == 0 and out == "31", (rc, out, err)

    # 2. Immutable let rejection
    p = subprocess.run([RUSH, "--target=x86_64", "--emit-asm", "-e", "let x = 1; x = 2; x"], capture_output=True, text=True)
    assert p.returncode != 0, "expected compile error when reassigning immutable `let`"

    # 3. Control flow: if/else, while, break
    code_loop = """
mut s = 0
mut i = 1
while i <= 100 {
    if i == 11 { break }
    s += i
    i += 1
}
s
"""
    rc, out, err = compile_and_run_x64(code_loop)
    assert rc == 0 and out == "55", (rc, out, err)

    # 4. Recursive functions & 6-arg System V AMD64 ABI
    code_fn = """
fn fib(n) {
    if n <= 1 { return n }
    return fib(n - 1) + fib(n - 2)
}
fn add6(a, b, c, d, e, f) {
    return a + b + c + d + e + f
}
fib(20) + add6(1, 2, 3, 4, 5, 6)
"""
    # 6765 + 21 = 6786
    rc, out, err = compile_and_run_x64(code_fn)
    assert rc == 0 and out == "6786", (rc, out, err)

    # 5. Inline x86_64 asm() through unified compiler
    rc, out, err = compile_and_run_x64('let a = 41; asm("incq %rax", a)')
    assert rc == 0 and out == "42", (rc, out, err)

    # 6. Verify --target=arm64 still works identically on the same binary
    p_arm = subprocess.run([RUSH, "--target=arm64", "-e", "40 + 2"], capture_output=True, text=True)
    assert p_arm.returncode == 0 and p_arm.stdout.strip() == "42", (p_arm.returncode, p_arm.stdout, p_arm.stderr)


if __name__ == "__main__":
    test_unified_x64_target()
    print("Unified rush-asm --target=x86_64 tests passed (Mach-O x86_64 AOT, let/mut, if/while/break, fib(20), 6-arg ABI, inline asm)")
