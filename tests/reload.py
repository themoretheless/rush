"""Darwin/arm64 regression test for the lifetime of the ordinary JIT arena.

Run in a fresh process so earlier high-water marks cannot hide leaked pages.
"""

import ctypes as c
import os
from pathlib import Path
import resource
import sys

PROGRAM = b"""
fn touch() -> int {
    mut total = 0
    for i in irange(0, 12) {
        let a = i64_buf(32764)
        if a[0] != 0 || a[32763] != 0 { return -1 }
        buf_fill(a, i+1)
        total += a[37]
    }
    return total
}
touch()
"""


def execute(path):
    lib = c.CDLL(os.fsdecode(path))
    lib.rush_asm_compile.argtypes = [c.c_char_p, c.c_size_t, c.c_int]
    lib.rush_asm_compile.restype = c.c_void_p
    lib.rush_asm_exec.argtypes = [c.c_void_p, c.POINTER(c.c_int64)]
    lib.rush_asm_exec.restype = c.c_int
    lib.rush_asm_free.argtypes = [c.c_void_p]
    lib.rush_asm_free.restype = None
    program = lib.rush_asm_compile(PROGRAM, len(PROGRAM), 0)
    if not program:
        raise RuntimeError("compile failed")
    try:
        result = (c.c_int64 * 4)()
        for _ in range(2):
            rc = lib.rush_asm_exec(program, result)
            if rc or result[:3] != [0, 0, 78]:
                raise RuntimeError((rc, list(result)))
    finally:
        lib.rush_asm_free(program)
    if system.dlclose(lib._handle):
        raise RuntimeError("dlclose failed")
    if system.dlopen(path, os.RTLD_NOLOAD | os.RTLD_NOW):
        raise RuntimeError("library still resident after dlclose")


def peak():
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 2**20


if __name__ == "__main__":
    if sys.platform != "darwin":
        raise SystemExit("This check expects Darwin ru_maxrss in bytes.")
    system = c.CDLL(None)
    system.dlclose.argtypes = [c.c_void_p]
    system.dlclose.restype = c.c_int
    system.dlopen.argtypes = [c.c_char_p, c.c_int]
    system.dlopen.restype = c.c_void_p
    path = os.fsencode(Path(sys.argv[1]).resolve(strict=True))
    for _ in range(5):
        execute(path)
    baseline = peak()
    for _ in range(40):
        execute(path)
    growth = peak() - baseline
    print(f"40 reloads after warm-up: peak RSS grew by {growth:.2f} MiB")
    # The old persistent calloc leaked 1 MiB per unload. Allow ample
    # room for malloc caches, loader metadata and Python objects.
    if growth > 16:
        raise SystemExit("unexpected peak memory growth after dlclose")
