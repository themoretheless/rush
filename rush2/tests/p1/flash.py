"""Trace the actual return from Metal and check the O/LSE used in backward.

Instrument a private copy of std. With --require-metal the eligible calls
must reach the device and succeed. In all modes inject an error into a
second build to verify fallback even on a host without a GPU.
"""

import itertools
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

if not __debug__:
    raise RuntimeError("run with assertions enabled")


def edit(path, old, new):
    text = path.read_text()
    assert text.count(old) == 1, (path, old)
    path.write_text(text.replace(old, new))


def trace(lib, fail):
    nn = lib / "nn.rush"
    syslib = lib / "sys.rush"
    # Count completed CPU forwards, and inspect the tape at its point of use.
    edit(nn, "    (out, lse)\n}", '    print("cpu")\n    (out, lse)\n}')
    marker = "let lse = self.values[lse_at..lse_at + t * h]"
    edit(nn, marker, marker + """
                let ref = flash_attention_cpu(q, k, v, causal: causal)
                let out_diff = flash_error(o.flatten(), ref.0.flatten())
                let lse_diff = flash_error(lse, ref.1)
                print(f"saved o={out_diff:.2e} lse={lse_diff:.2e}")""")
    with nn.open("a") as f:
        f.write("""
fn flash_error(x: [f32], y: [f32]) -> f32 {
    assert x.len() == y.len()
    mut worst: f32 = 0
    for i in 0..x.len() {
        let delta = (x[i] - y[i]).abs()
        assert delta < 1e-4, f"index {i} diff {delta}"
        worst = worst.max(delta)
    }
    worst
}
""")
    call = "rt_metal_flash_attn(Ptr.of(mut args))"
    if fail:
        edit(syslib, "{ rt_mps_available() == 1 }", "{ true }")
    result = "-5" if fail else call
    edit(syslib, call, f'let status = {result}\n    print(f"metal {{status}}")\n    status')


def check(log, mode):
    lines = iter(log.splitlines())
    for t, d, causal in itertools.product((319, 320), (128, 129), ("false", "true")):
        case = f"case {t} {d} {causal}"
        assert next(lines) == case
        routes = []
        for eligible in (False, t >= 320, True, t >= 320, False):
            # CPU reference, auto, explicit, recorded forward, tape reference.
            tries = eligible and d <= 128 and mode != "cpu"
            actual = next(lines)
            if tries and mode == "error":
                assert actual == "metal -5", (case, actual)
                actual += " -> " + next(lines)
                assert actual == "metal -5 -> cpu", (case, actual)
            else:
                assert actual == ("metal 0" if tries else "cpu"), (case, actual)
            routes.append(actual)
        saved, diff = next(lines), next(lines)
        assert saved.startswith("saved ") and diff.startswith("diff ")
        print(mode, case, "auto/explicit/tape", routes[1:4], saved, diff)
    assert not list(lines)


for mode in ("metal" if "--require-metal" in sys.argv else "cpu", "error"):
    with tempfile.TemporaryDirectory() as tmp:
        lib = Path(tmp) / "std"
        exe = Path(tmp) / "flash"
        shutil.copytree("std", lib)
        trace(lib, mode == "error")
        if mode == "cpu":
            edit(lib / "sys.rush", "{ rt_mps_available() == 1 }", "{ false }")
        subprocess.run(
            [sys.argv[1], "--std", lib, "build", "--verify", "tests/p1/flash.rush", "-o", exe],
            check=True,
        )
        check(subprocess.check_output([exe], text=True), mode)
