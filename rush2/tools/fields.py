"""Every value `Name { field: ... }` of the compiler's sources names each field of its structure exactly once; at most 32 fields."""
import re
import sys

text = {}
for path in sys.argv[1:]:
    with open(path, encoding="utf-8") as f:
        s = re.sub(r'"[^"\n]*"', lambda m: '"' + "_" * (len(m[0]) - 2) + '"', f.read())
    text[path] = re.sub(r"//[^\n]*", lambda m: " " * len(m[0]), s)


def parts(s, at):
    """Names in front of a colon between the brace at `at` and its end, outside of inner braces and parentheses"""
    depth, out, i = 0, [], at
    while i < len(s):
        c = s[i]
        if c in "{([":
            depth += 1
        elif c in "})]":
            depth -= 1
            if depth == 0:
                return out
        elif depth == 1 and (m := re.compile(r"(\w+)\s*:").match(s, i)) and not s[i - 1].isalnum() and s[i - 1] != "_":
            out.append(m[1])
            i = m.end() - 1
        i += 1
    return out


struct = {}
for path, s in text.items():
    for m in re.finditer(r"^struct (\w+) \{", s, re.M):
        struct[m[1]] = parts(s, m.end() - 1)
bad = seen = 0
for name, f in struct.items():
    if len(f) > 32:
        bad += 1
        print(f"FAILED {name} has {len(f)} fields, the seed knows 32")
for path, s in text.items():
    for m in re.finditer(r"(?<!struct )\b([A-Z]\w*) \{(?=\s*\w+\s*:)", s):
        if m[1] not in struct:
            continue
        got, want = parts(s, m.end() - 1), struct[m[1]]
        seen += 1
        if sorted(got) != sorted(want):
            bad += 1
            line = s.count("\n", 0, m.start()) + 1
            print(f"FAILED {path}:{line}: {m[1]} lacks {sorted(set(want) - set(got))}, too much {sorted(set(got) - set(want))}")
print(f"fields: {seen} values of {len(struct)} structures, {bad} failed")
sys.exit(bad > 0)
