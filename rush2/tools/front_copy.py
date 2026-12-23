#!/usr/bin/env python3
"""front_copy.py FILE   writes functions that copy a front end (struct Front with everything below it) and give its memory back, from the declarations in
compiler/*.r. The server copies the front end that knows the library for every cell instead of reading the library again; a field that is new
is copied without anybody having to think of it."""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def structs():
    found = {}
    for path in sorted(glob.glob(f"{ROOT}/compiler/*.r")):
        text = re.sub(r"//[^\n]*", "", open(path).read())
        for m in re.finditer(r"^struct (\w+)\s*\{(.*?)\}", text, re.S | re.M):
            found[m.group(1)] = [tuple(x.strip() for x in part.split(":", 1)) for part in m.group(2).split(",") if ":" in part]
    return found


def main():
    known, order, out = structs(), [], ["// Made by tools/front_copy.py from the structures of the front end: not to be changed by hand\n"]

    def visit(name):
        if name in order:
            return
        order.append(name)
        for _, t in known[name]:
            if t in known:
                visit(t)
            elif t not in ("int", "bool", "i64_buf", "u8_buf"):
                sys.exit(f"front_copy.py: {name} has a field of type {t}, which nobody has taught this tool to copy")

    visit("Front")
    for name in order:
        if name in ("Ints", "Bytes"):
            continue
        parts = []
        for field, t in known[name]:
            parts.append(f"{field}: " + (f"copy_of_{t}(x.{field})" if t in known or t.endswith("_buf") else f"x.{field}"))
        out.append(f"fn copy_of_{name}(x: {name}) -> {name} {{\n    return {name} {{ {', '.join(parts)} }}\n}}\n")
        lines = [f"    release_{t}(h, x.{field})\n" for field, t in known[name] if t in known or t.endswith("_buf")]
        out.append(f"fn release_{name}(mut h: Host, x: {name}) {{\n{''.join(lines)}}}\n")
    out.append("""fn copy_of_Ints(x: Ints) -> Ints {
    // Room behind the end, so that the first new row does not move everything
    // One without rows may be a table that is used by its places
    if x.n == 0 { return Ints { d: copy_of_i64_buf(x.d), n: 0 } }
    mut to = i64_buf(x.n + x.n / 16 + 64)
    copy_of_memory(host_addr_i(to), host_addr_i(x.d), x.n * 8)
    return Ints { d: to, n: x.n }
}
fn copy_of_Bytes(x: Bytes) -> Bytes {
    mut to = u8_buf(x.n + x.n / 16 + 64)
    copy_of_memory(host_addr(to), host_addr(x.d), x.n)
    return Bytes { d: to, n: x.n }
}
fn copy_of_i64_buf(x: i64_buf) -> i64_buf {
    mut to = i64_buf(len(x))
    copy_of_memory(host_addr_i(to), host_addr_i(x), len(x) * 8)
    return to
}
fn copy_of_u8_buf(x: u8_buf) -> u8_buf {
    mut to = u8_buf(len(x))
    copy_of_memory(host_addr(to), host_addr(x), len(x))
    return to
}
// The compiler language gives no memory back by itself. A front end that nobody uses any more loses its whole pages: they are zero afterwards
fn release_Ints(mut h: Host, x: Ints) { release_i64_buf(h, x.d) }
fn release_Bytes(mut h: Host, x: Bytes) { release_u8_buf(h, x.d) }
fn release_i64_buf(mut h: Host, x: i64_buf) { release_memory(h, host_addr_i(x), len(x) * 8) }
fn release_u8_buf(mut h: Host, x: u8_buf) { release_memory(h, host_addr(x), len(x)) }
fn release_memory(mut h: Host, at: int, n: int) {
    let from = (at + 16383) / 16384 * 16384
    let to = (at + n) / 16384 * 16384
    // Private, nobody else's, at this place
    if to > from { host_c6(h, "mmap", from, to - from, 3, 4114, 0 - 1, 0) }
}
fn copy_of_memory(to: int, from: int, n: int) {
    if n <= 0 { return }
    mut words = i64_buf(3)
    words[0] = to
    words[1] = from
    words[2] = n
    host_copy(words)
}
""")
    text = "\n".join(out)
    os.makedirs(os.path.dirname(os.path.abspath(sys.argv[1])), exist_ok=True)
    if not os.path.exists(sys.argv[1]) or open(sys.argv[1]).read() != text:
        with open(sys.argv[1], "w") as f:
            f.write(text)


main()
