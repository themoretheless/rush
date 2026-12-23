"""The loops of a program compiled by rush, without those that hold another one: `rush asm FILE | python3 -I tools/hotloops.py [FUNCTION] [LINES]`.
With LINES, longer loops are only named. LINES as FROM..TO (hex) prints that range instead."""  # RANGE
import re
import subprocess
import sys
import tempfile

want = sys.argv[1] if len(sys.argv) > 1 else ""
span = sys.argv[2].split("..") if len(sys.argv) > 2 and ".." in sys.argv[2] else None
most = 9999 if span else int(sys.argv[2]) if len(sys.argv) > 2 else 60
name, rows = "", {}
for line in sys.stdin:
    if m := re.match(r"(\S+):$", line):
        name = m[1]
        rows[name] = []
    elif m := re.match(r"\s*([0-9a-f]+)\s+([0-9a-f]{8})\b(.*)", line):
        rows[name].append((int(m[1], 16), int(m[2], 16), m[3].strip()))


def target(at, w):
    def signed(v, n):
        return v - (1 << n) if v >> (n - 1) & 1 else v
    if w >> 26 == 5:
        return at + 4 * signed(w & 0x3FFFFFF, 26)
    if w >> 24 == 0x54 or w >> 25 & 0x3F == 0x1A:
        return at + 4 * signed(w >> 5 & 0x7FFFF, 19)
    if w >> 25 & 0x3F == 0x1B:
        return at + 4 * signed(w >> 5 & 0x3FFF, 14)
    return None


def text(words):
    with tempfile.TemporaryDirectory() as d:
        with open(d + "/a.s", "w") as f:
            f.write(".text\n" + "".join(f".inst 0x{w:08x}\n" for w in words))
        subprocess.run(["clang", "-arch", "arm64", "-c", d + "/a.s", "-o", d + "/a.o"], check=True)
        r = subprocess.run(["objdump", "-d", "--no-show-raw-insn", "--mattr=+all", d + "/a.o"], capture_output=True, text=True)
    return [re.sub(r"\s+", " ", re.sub(r"0x[0-9a-f]+ <[^>]*>", "", m[1])).strip() for m in re.finditer(r"^\s*[0-9a-f]+:\s*(.*)$", r.stdout, re.M)]


for f, r in rows.items():
    if want and want not in f:
        continue
    back = sorted({(target(at, w), at) for at, w, _ in r if (t := target(at, w)) is not None and t <= at})
    inner = [(a, b) for a, b in back if not any(a <= c and d <= b and (c, d) != (a, b) for c, d in back)]
    for a, b in [(int(span[0], 16), int(span[1], 16))] if span else inner:
        body = [x for x in r if a <= x[0] <= b]
        print(f"== {f} {a:x}..{b:x}: {len(body)} instructions")
        if len(body) > most:
            continue
        asm = text([w for _, w, _ in body])
        for (at, w, note), t in zip(body, asm if len(asm) == len(body) else ["?"] * len(body)):
            to = target(at, w)
            print(f"  {at:5x}  {t}{f'   -> {to:x}' if to is not None else ''}   {note}".rstrip())
