#!/usr/bin/env python3
"""Print the machine code of a v1 program, function by function.

  tools/v1dis.py v1/fib.r           every function
  tools/v1dis.py v1/fib.r calls     functions whose name contains the word

The code is what `rush --emit-asm` writes; the names come from `rush --disasm`, which lists the same
functions in the same order. v1 compiles a function of a library at its first call, in the middle of
the caller, so functions are nested. The last lines are the remarks of the loop compiler.
"""

import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RUSH = json.loads((ROOT / "implementations.json").read_text())["vars"]["v1"] + "/build/rush"
FRAME = "x29, x30, [sp, #-0x50]!"  # every v1 function starts by saving these


def output(*command):
    return subprocess.run(command, capture_output=True, text=True, check=True).stdout


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    source, wanted = sys.argv[1], "".join(sys.argv[2:3])
    listing = output(RUSH, "--io", "--disasm", "--check", source)
    names = re.findall(r"^<(.*)>:", listing, re.M)
    with tempfile.TemporaryDirectory() as directory:
        assembly, binary = f"{directory}/a.s", f"{directory}/a.o"
        Path(assembly).write_text(output(RUSH, "--io", "--emit-asm", source))
        output("clang", "-arch", "arm64", "-c", assembly, "-o", binary)
        code = output("objdump", "-dr", "--no-show-raw-insn", binary)
    functions, unfinished = [], []
    for line in code.splitlines():
        if FRAME in line:
            functions.append([])
            unfinished.append(functions[-1])
        if unfinished and re.match(r"\s+[0-9a-f]+:", line):
            unfinished[-1].append(line.expandtabs(4))
            if line.split()[1:] == ["ret"]:
                unfinished.pop()
    for i, body in enumerate(functions):
        name = names[i] if i < len(names) else f"function {i}"
        if wanted in name:
            print(f"<{name}> {len(body)} instructions", *body, "", sep="\n")
    print(*re.findall(r"^;.*", listing, re.M), sep="\n")


if __name__ == "__main__":
    main()
