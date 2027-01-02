"""Exercise the CUDA cache selection on tiny inputs, without modifying a checkout."""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

if not __debug__:
    raise RuntimeError("run with assertions enabled")

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    program = root / "cuda"
    subprocess.run([sys.argv[1], "build", "--verify", "tests/cuda.rush", "-o", program], check=True)
    env = os.environ.copy()
    for name in ("RUSH1", "RUSH_STD", "RUSH_BIN", "EXTRA", "FULL"):
        env.pop(name, None)

    def inspect():
        output = subprocess.check_output([program, "--cache-status"], cwd=root, env=env, text=True)
        return output.split()

    inputs = (
        "runtime/layout.inc", "runtime/system.inc", "runtime/arm64/rt.inc",
        "runtime/arm64/cuda.S", "runtime/arm64/gpu_shared.inc",
        "tests/gpu/fakecuda/fakecuda.c", "tests/gpu/ptxi/ptxi_run.c",
        "tests/gpu/cudart/build.rush", "tests/gpu/rush/matmul.rush", "tests/rt/code.S",
        "tests/run.rush", "tests/cuda.rush", "compiler/ptx.r", "tools/make.rush", "std/sys.rush",
        "build/rush", "build/front_copy.r", "build/snap_tables.r", "build/library.o",
        "build/home.o", "build/cell.o", "build/seed/build/rush", "build/seed/build/obj/aot_main.o",
        "build/seed/build/librush_asm.a",
    )
    marker = root / "build/cudart/full.ok"
    marker.parent.mkdir(parents=True)
    for name in inputs:
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"A")
    assert inspect()[0] == "full"
    marker.write_text("obsolete cksum\n")
    mode, key = inspect()
    assert mode == "full" and len(key) == 64
    marker.write_text(key + "\n")
    assert inspect() == ["cached", key]
    for name in inputs:
        path = root / name
        old = path.stat()
        path.write_bytes(b"B")
        os.utime(path, ns=(old.st_atime_ns, old.st_mtime_ns))
        mode, changed = inspect()
        assert mode == "full" and changed != key, name
        path.write_bytes(b"A")
        assert inspect() == ["cached", key], name
    new = root / "tests/gpu/rush/extra.rush"
    new.write_bytes(b"A")
    assert inspect()[0] == "full"
    new.unlink()
    assert inspect() == ["cached", key]
    for name in ("build/front_copy.r", "build/seed/build/rush"):
        path = root / name
        path.unlink()
        assert inspect() == ["full", "incomplete"]
        path.write_bytes(b"A")
        assert inspect() == ["cached", key]
    (root / "build/seed").rename(root / "alternate")
    env["RUSH1"] = "alternate"
    mode, alternate = inspect()
    assert mode == "full" and len(alternate) == 64 and alternate != key
    env["RUSH1"] = str(root / "alternate")
    assert inspect() == [mode, alternate]
    (root / "alternate").rename(root / "build/seed")
    env.pop("RUSH1")
    assert inspect() == ["cached", key]
    # An unsuccessful forced refresh must invalidate even a matching marker.
    result = subprocess.run([program], cwd=root, env=dict(env, FULL="1"), capture_output=True)
    assert result.returncode != 0 and not marker.exists(), result
    print(f"CUDA cache: {len(inputs)} content changes, addition, reuse and failed refresh passed")
