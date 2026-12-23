#!/usr/bin/env python3
"""Print the innermost loops of a program built by run.py, as machine code.

  tools/loops.py sum_i64.v1            every innermost loop of build/bin/sum_i64.v1
  tools/loops.py sum_i64.rust -m 8     loops of at least 8 instructions
  tools/loops.py sum_i64.v1 --all      nested loops as well, up to 200 instructions

A v1 program has no symbols of its own; its code is what stands before the first symbol of the runtime.
"""

import argparse
import re
import subprocess
from pathlib import Path

BIN = Path(__file__).resolve().parent.parent / "build" / "bin"


def functions(binary):
    """Yields name and [(address, text)] for each function that comes from the program itself."""
    listing = subprocess.run(["objdump", "-d", "--no-show-raw-insn", binary], capture_output=True, text=True).stdout
    name, body = None, []
    for line in listing.splitlines():
        if m := re.match(r"^[0-9a-f]+ <(.*)>:$", line):
            if body:
                yield name, body
            name, body = m[1], []
        elif m := re.match(r"^\s*([0-9a-f]+):\s+(.*)$", line):
            body.append((int(m[1], 16), re.sub(r"\s+", " ", m[2].split(" ; ")[0].split("<")[0]).strip()))
    if body:
        yield name, body


def own(binary, name):
    crate = binary.name.split(".")[0]
    if binary.suffix.startswith(".v2"):     # everything but the runtime and the text and number functions of main
        return not re.match(r"_rt|__stubs|_core\.(text\.valid|decimal|fmt|mem\.grow)", name)
    return name == "__text" if binary.suffix == ".v1" else f"{len(crate)}{crate}" in name


def loops(body, longest):
    index = {address: i for i, (address, _) in enumerate(body)}
    found = set()
    for i, (address, text) in enumerate(body):
        m = re.match(r"(b|b\.\w+|cbn?z|tbn?z) (?:.*, )?0x([0-9a-f]+)$", text)
        if m and int(m[2], 16) <= address and int(m[2], 16) in index and i - index[int(m[2], 16)] < longest:
            found.add((index[int(m[2], 16)], i))
    return sorted(found)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("program")
    parser.add_argument("-m", "--least", type=int, default=3)
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--functions", action="store_true", help="only list the functions and their sizes")
    options = parser.parse_args()
    binary = BIN / options.program
    for name, body in functions(binary):
        if options.functions:
            print(f"{len(body):6} {name}")
            continue
        if not own(binary, name):
            continue
        found = loops(body, 200)
        for a, b in found:
            nested = any((c, d) != (a, b) and a <= c and d <= b for c, d in found)
            if b - a + 1 < options.least or nested and not options.all:
                continue
            if name.endswith("3arg") or any(text.endswith("#0x30") and text.startswith("sub") for _, text in body[a:b]):
                continue  # the parser of the command line
            print(f"\n{name[-60:]}: {b - a + 1} instructions")
            for address, text in body[a:b + 1]:
                print(f"  {address & 0xffffff:6x}  {text}")


if __name__ == "__main__":
    main()
