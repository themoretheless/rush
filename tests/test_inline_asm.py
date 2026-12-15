#!/usr/bin/env python3
import os
import subprocess
import sys

BUILD_DIR = sys.argv[1] if len(sys.argv) > 1 else "build"
BIN = os.path.join(BUILD_DIR, "rush-asm")


def run_arm64(code: str):
    p = subprocess.run([BIN, "-e", code], capture_output=True, text=True)
    return p.returncode, p.stdout.strip(), p.stderr.strip()


def test_arm64_inline_asm():
    code = """
let a = asm("mov x0, #42")
let b = asm("add x0, x0, #8; nop; dmb ish", a)
let c = asm("add x0, x0, x1", b, 10)
let d = asm("lsl x0, x0, #2; .word 0x91000400", c)
let lz = asm("clz x0, x0", 1)
let t = asm("cntvct")
d + lz + (t > 0)
"""
    # a=42, b=50, c=60, d=240+1=241, clz(1)=63, t>0 -> 241+63+1 = 305
    rc, out, err = run_arm64(code)
    assert rc == 0 and out == "305", (rc, out, err)

    rc, out, err = run_arm64('asm("invalid_arm64_op")')
    assert rc != 0, "expected compile error for unknown ARM64 asm mnemonic"


if __name__ == "__main__":
    test_arm64_inline_asm()
    print("ARM64 inline asm() tests passed (mnemonics, 0/1/2 inputs, .word raw opcodes, clz, cntvct)")
