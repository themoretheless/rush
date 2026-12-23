#!/usr/bin/env python3
"""rights_rush.py [--check]   makes std/rights.rush from compiler/rights.r

The server (compiler language) and the library (Rush) have to decide alike what a right covers. So there is one text,
and this is its translation: bytes in a List<u8>, `mut` in calls, methods for functions. --check: says whether the
file in std/ is the translation of the present source. Both are compared with one table of decisions (tests/sys.sh).
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HEAD = '''//! Rights as texts, and the comparison that decides whether one covers what a program wants to open (spec 5.1).
//! Made from compiler/rights.r by tools/rights_rush.py: change it there. The server uses that one for cells and tests,
//! the library this one for programs that a person started.

/// The same n bytes?
fn same_run(a: [u8], p: int, b: [u8], q: int, n: int) -> bool {
    n >= 0 && n <= a.len() - p && n <= b.len() - q && a[p..p + n] == b[q..q + n]
}

/// Appends bytes so that a person sees what is there: signs that turn the text around or cannot be seen as \\u{...}
fn put_plain(mut o: List<u8>, d: [u8]) {
    for c in (str.from_utf8(d) ?? "?").chars() {
        let u = int(c)
        if u < 32 && u != 9 && u != 10 || 127 <= u < 160 || 0x200e <= u <= 0x200f || 0x2028 <= u <= 0x202e || 0x2060 <= u <= 0x206f || u == 0xfeff || 0xe0000 <= u < 0xe1000 {
            o.extend(f"\\\\u{{{u:x}}}".bytes())
        } else { o.extend(f"{c}".bytes()) }
    }
}
'''


def args(s, i):
    """The arguments of a call whose bracket is at i: (list, place behind the closing one)"""
    out, depth, at, j, quote = [], 0, i + 1, i, False
    while j < len(s):
        c = s[j]
        if c == '"':
            quote = not quote
        elif not quote and c in "([{":
            depth += 1
        elif not quote and c in ")]}":
            depth -= 1
            if depth == 0:
                out.append(s[at:j].strip())
                return [x for x in out if x], j + 1
        elif not quote and c == "," and depth == 1:
            out.append(s[at:j].strip())
            at = j + 1
        j += 1
    raise SystemExit("rights_rush: a bracket is not closed in " + s)


def wrap(v):
    return v if re.fullmatch(r"\d+", v) else "u8.wrapping(%s)" % v


def part(d, a, n):
    if a == "0":
        return d if n == d + ".len()" else "%s[..%s]" % (d, n)
    g = re.fullmatch(r"(\w+) - " + re.escape(a) + r"( - .*)?", n)
    if g:
        return "%s[%s..%s%s]" % (d, a, g.group(1), g.group(2) or "")
    return "%s[%s..%s + %s]" % (d, a, a, n)


CALLS = {
    "irange": lambda a: "%s..%s" % (a[0], a[1]),
    "len": lambda a: "%s.len()" % a[0],
    "bytes_new": lambda a: "List<u8>.with_capacity(%s)" % a[0],
    "put": lambda a: "%s.push(%s)" % (a[0], wrap(a[1])),
    "put_str": lambda a: "%s.extend(%s.bytes())" % (a[0], a[1]),
    "put_slice": lambda a: "%s.extend(%s)" % (a[0], part(a[1], a[2], a[3])),
    "put_int": lambda a: '%s.extend(f"{%s}".bytes())' % (a[0], a[1]),
    "put_hex": lambda a: '%s.extend(f"{%s:0%sx}".bytes())' % (a[0], a[1], a[2]),
    "put_plain": lambda a: "put_plain(mut %s, %s)" % (a[0], part(a[1], a[2], a[3])),
}


def calls(code, muts):
    """Calls in a piece of text, the inner ones first."""
    i = 0
    while True:
        g = re.compile(r"(?<![\w.])([a-z]\w*)\(").search(code, i)
        if not g:
            return code
        name, at = g.group(1), g.start(1)
        i = g.end()
        if code[:at].rstrip().endswith("fn") or name not in CALLS and name not in muts:
            continue
        a, end = args(code, g.end() - 1)
        a = [calls(x, muts) for x in a]
        if name in CALLS:
            new = CALLS[name](a)
        else:
            new = "%s(%s)" % (name, ", ".join("mut " + x if k in muts[name] and not x.startswith("mut ") else x for k, x in enumerate(a)))
        code = code[:at] + new + code[end:]
        i = at + len(new)


def line(s, muts, texts):
    code, mark, note = s.partition("//")
    if code.count('"') % 2:
        code, mark, note = s, "", ""
    code = re.sub(r"\b([a-z]\w*(?:\.(?:home|root|conf))?)\.d\b", r"\1", code)
    code = re.sub(r"\b([a-z]\w*(?:\.(?:home|root|conf))?)\.n = 0\b", r"\1.clear()", code)
    code = re.sub(r"\b([a-z]\w*(?:\.(?:home|root|conf))?)\.n = ([^;}]+?)(?= ;| }|$)", r"\1.truncate(\2)", code)
    code = re.sub(r"\b([a-z]\w*(?:\.(?:home|root|conf))?)\.n -= ([^;}]+?)(?= ;| }|$)", r"\1.truncate(\1.len() - \2)", code)
    code = re.sub(r"\b([a-z]\w*(?:\.(?:home|root|conf))?)\.n\b", r"\1.len()", code)
    code = re.sub(r"\((\w+\[[^\]]*\]) << 8\)", r"(int(\1) << 8)", code)
    for t in texts:
        code = re.sub(r"\b%s\[([^\]]*)\]" % t, r"%s.byte_at(\1)" % t, code)
    if not re.match(r"\s*fn ", code) or "{ return" in code:
        code = calls(code, muts)
    return code + mark + note


def types(s):
    s = re.sub(r"mut (\w+): Bytes", r"mut \1: List<u8>", s)
    if "struct Places" in s:
        return s.replace("Bytes", "List<u8>")
    return s.replace(": Bytes", ": [u8]").replace("u8_buf", "[u8]")


def made():
    src = open(os.path.join(ROOT, "compiler/rights.r"), encoding="utf-8").read()
    # The compiler has one space of names, a module of the library its own
    for old, new in (("RightPlaces", "Places"), ("put_right_path", "put_path"), ("near_right", "is_near"), ("RK_", "K_")):
        src = src.replace(old, new)
    muts = {}
    for name, ps in re.findall(r"^fn (\w+)\(([^)]*)\)", src, re.M):
        m = [i for i, p in enumerate(ps.split(",")) if p.strip().startswith("mut ")]
        if m:
            muts[name] = m
    out, texts = [], []
    for s in src.split("\n"):
        g = re.match(r"fn \w+\(([^)]*)\)", s)
        if g:
            texts = re.findall(r"(\w+): str", g.group(1))
        s = line(s, muts, texts)
        out.append(types(s) if re.match(r"(fn|struct) ", s) else s)
    body = "\n".join(out)
    first = body.index("\n\n")                                   # the comment of the source file is replaced by HEAD
    note = body[:first]
    forms = note[note.index("// Normal form"):]
    return HEAD + "\n" + forms + "\n" + body[first + 1:].rstrip("\n") + "\n"


def main():
    # Each runs once for each opening: the optimiser need not make them larger
    text = re.sub(r"^fn ", "@cold fn ", made(), flags=re.M)
    path = os.path.join(ROOT, "std/rights.rush")
    if "--check" in sys.argv:
        same = os.path.exists(path) and open(path, encoding="utf-8").read() == text
        print("std/rights.rush is " + ("the translation of compiler/rights.r" if same else "OLD: python3 tools/rights_rush.py"))
        sys.exit(0 if same else 1)
    open(path, "w", encoding="utf-8").write(text)


main()
