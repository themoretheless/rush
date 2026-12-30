"""Optional SysV machine-code test. From rush2 use Python with bochscpu-python 0.4.0.
Requires clang and ld.lld or rust-lld. No system image or GPU is involved.
"""

import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import bochscpu as bx
import bochscpu.memory as mem
from bochscpu import cpu


def build(folder):
    objects = []
    for src in (
        "tests/x64/avx512_kernels.c",
        "runtime/x64/kernels_avx512.S",
        "runtime/x64/product.S",
    ):
        obj = folder / (Path(src).stem + ".o")
        subprocess.run(
            [
                "clang",
                "--target=x86_64-linux-gnu",
                "-ffreestanding",
                "-fno-stack-protector",
                "-O2",
                "-fno-vectorize",
                "-fno-slp-vectorize",
                "-c",
                src,
                "-o",
                obj,
            ],
            check=True,
        )
        objects.append(obj)
    ld = shutil.which("ld.lld")
    if not ld:
        root = subprocess.check_output(
            ["rustc", "--print", "sysroot"], text=True
        ).strip()
        ld = next(Path(root).glob("lib/rustlib/*/bin/rust-lld"))
    script = folder / "test.ld"
    # Entry calls main, saves the result in EBX and gets the runtime mask in EAX.
    script.write_text("""SECTIONS {
      . = 0x10000;
      .text : {
        BYTE(0xe8) LONG(main - 0x10005)
        BYTE(0x89) BYTE(0xc3)
        BYTE(0xe8) LONG(rt_x64_features - 0x1000c)
        BYTE(0xf4)
        *(.text*)
      }
      .rodata : { *(.rodata*) }
      .data : { *(.data*) *(rt_syms) }
      .bss : { *(.bss*) }
      ASSERT(. < 0x60000, "image overlaps stack")
    }""")
    image = folder / "kernel.bin"
    subprocess.run(
        [ld, "-flavor", "gnu", "-T", script, "--oformat=binary", "-o", image, *objects],
        check=True,
    )


def run(image, zmm):
    session = bx.Session()
    state = bx.State()
    cpu.set_long_mode(state)
    state.cr4 |= 0x40600  # OSXMMEXCPT, OSFXSR and OSXSAVE
    state.cr0 &= ~(1 << 16)  # supervisor writes to the model's read-only mappings
    state.xcr0 = 0xE7 if zmm else 7
    state.mxcsr, state.rflags = 0x1F80, 2
    state.rip, state.rsp, state.cr3 = 0x10000, 0x70000, 0x100000
    for name in ("cs", "ds", "ss", "es", "fs", "gs"):
        seg = bx.Segment()
        seg.attr, seg.selector = (0x209B, 8) if name == "cs" else (0xC093, 16)
        seg.limit, seg.present = 0xFFFFFFFF, True
        setattr(state, name, seg)

    table = mem.PageMapLevel4Table()
    pages = []
    for addr in range(state.rip, state.rsp, 4096):
        table.insert(addr, addr, 7)
        pages.append((mem.allocate_host_page(), addr))
    tables = table.commit(state.cr3)
    for host, guest in pages + tables:
        mem.page_insert(guest, host)
    for i in range(0, len(image), 4096):
        mem.phy_write(state.rip + i, list(image[i : i + 4096]))
    session.cpu.state = state
    errors = []

    def fault(s, idx, num, code):
        errors.append(f"exception {num}/{code} at {s.cpu.state.rip:#x}")
        s.stop()

    hook = bx.Hook()
    hook.exception = fault
    hook.hlt = lambda s, idx: s.stop()
    session.run([hook])
    end = session.cpu.state
    for host, guest in pages + tables:
        mem.page_remove(guest)
    for host, _ in pages:
        mem.release_host_page(host)
    print(f"XCR0={end.xcr0:#x} features={end.rax:#x} failing_line={end.rbx}")
    if errors or end.rip != 0x1000D or end.rbx or bool(end.rax & 4) != zmm:
        raise RuntimeError(errors or "unexpected dispatch or numerical failure")


if __name__ == "__main__":
    if len(sys.argv) == 3:
        run(Path(sys.argv[1]).read_bytes(), sys.argv[2] == "zmm")
    else:
        with tempfile.TemporaryDirectory() as tmp:
            build(Path(tmp))
            for mode in ("base", "zmm"):
                subprocess.run(
                    [sys.executable, __file__, Path(tmp) / "kernel.bin", mode],
                    check=True,
                )
