"""Writes the functions that save and load the tables of the front end after the library has been read: snapgen.py ROOT,ROOT FILE.r... >snap_tables.r
One function for each structure below ROOT, the same for both directions. A field ROOT.NAME given with -NAME is left out. A field of a type that is not known here is an error, so a new table
cannot be forgotten."""
import re
import sys

roots, paths = sys.argv[1].split(","), [a for a in sys.argv[2:] if a[0] != "-"]
left = {a[1:] for a in sys.argv[2:] if a[0] == "-"}
struct = {}
for p in paths:
    s = re.sub(r'"[^"\n]*"', '""', open(p, encoding="utf-8").read())
    s = re.sub(r"//[^\n]*", "", s)
    for m in re.finditer(r"^struct (\w+) \{(.*?)\}", s, re.M | re.S):
        struct[m[1]] = re.findall(r"(\w+)\s*:\s*(\w+)", m[2])
done, out, rows = set(), [], 0


def visit(name):
    global rows
    if name in done:
        return
    done.add(name)
    body = []
    for f, t in struct[name]:
        if name == roots[0] and f in left:
            continue
        if t == "int":
            body.append(f"    v.{f} = snap_int(s, v.{f})")
        elif t == "bool":
            body.append(f"    v.{f} = snap_int(s, b2i(v.{f})) != 0")
        elif t == "Ints":
            body.append(f"    snap_ints(s, v.{f})")
        elif t == "Bytes":
            body.append(f"    snap_bytes(s, v.{f})")
        elif t == "i64_buf":
            body.append(f"    if s.load {{ v.{f} = snap_buf(s) }} else {{ snap_buf_out(s, v.{f}) }}")
        elif t in struct:
            visit(t)
            body.append(f"    snap_{t}(s, v.{f})")
        else:
            sys.exit(f"snapgen.py: {name}.{f} has the type {t}, which nobody can save")
        rows += 1
    out.append(f"fn snap_{name}(mut s: Snap, mut v: {name}) {{\n" + "\n".join(body) + "\n}\n")


for r in roots:
    visit(r)
print(f"// Written by tools/snapgen.py: {len(done)} structures, {rows} fields\n")
print("\n".join(out))
