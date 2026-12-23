#!/usr/bin/env python3
"""contract.py [MODULE...]   compares the public declarations of the modules of this layer with spec/api/*.rush: names, order and
defaults of parameters, results, fields. What the contract does not have must not be public, and nothing may be missing."""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FILES = {"path": "path", "url": "url", "civil": "civil", "time": "time", "fs": "fs", "term": "term", "env": "env", "cli": "cli", "proc": "proc",
         "entropy": "entropy", "log": "log", "net": "net", "http": "http", "sql": "sql", "duration": "core/duration"}


def plain(s):
    """One form for a signature: no uses, no effects, blanks as they come least."""
    s = re.sub(r"\buses\b.*$|\b(requires|ensures)\b.*$|\b(notrap|noalloc|total)\b", "", s, flags=re.S)
    s = s.strip().rstrip("{").strip()
    return re.sub(r"\s*([(),:=!<>|&?.\[\]{}-])\s*", r"\1", re.sub(r"\s+", " ", s))


def string_end(t, i, form):
    """The place behind the text that begins with the quote at i; the values of an f-text may contain others."""
    i += 1
    while i < len(t) and t[i] != '"':
        if t[i] == "\\":
            i += 2
        elif form and t[i] == "{" and t[i:i + 2] != "{{":
            d = 1
            i += 1
            while d and i < len(t):
                if t[i] == '"':
                    i = string_end(t, i, t[i - 1] == "f") - 1
                elif re.match(r"'(\\.|[^\\'])'", t[i:i + 4]):
                    i += re.match(r"'(\\.|[^\\'])'", t[i:i + 4]).end() - 1
                d += (t[i] == "{") - (t[i] == "}")
                i += 1
        else:
            i += 2 if form and t[i:i + 2] in ("{{", "}}") else 1
    return i + 1


def bare(text):
    """Without comments, and texts that contain brackets or strokes are empty."""
    out, i = [], 0
    while i < len(text):
        c = text[i]
        if text.startswith("//", i):
            i = text.find("\n", i) if "\n" in text[i:] else len(text)
        elif text.startswith('"""', i):
            i = text.index('"""', i + 3) + 3
            out.append('""')
        elif c == '"':
            j = string_end(text, i, i > 0 and text[i - 1] == "f")
            out.append('""' if re.search(r"[{}\n]|//", text[i:j]) else text[i:j])
            i = j
        elif re.match(r"'(\\.|[^\\'])'", text[i:i + 4]):
            j = i + re.match(r"'(\\.|[^\\'])'", text[i:i + 4]).end()
            out.append("' '" if text[i + 1] in "{}\"" else text[i:j])
            i = j
        else:
            out.append(c)
            i += 1
    return "".join(out)


def pieces(s):
    """Fields of a structure: commas inside of brackets separate nothing."""
    out, d = [""], 0
    for c in s:
        d += (c in "(<[") - (c in ")>]")
        if c == "\n" or c == "," and d <= 0:
            out.append("")
            d = 0
        else:
            out[-1] += c
    return out


def functions(text, pub):
    """(owner, name) -> signature. Owner is a type or empty; functions of `impl TRAIT for T` count as public."""
    out, owner, depth, trait = {}, "", 0, False
    text = re.sub(r"@\w+(\((?:[^()\"]|\"[^\"]*\")*\))?\s*", "", bare(text))
    pos = 0
    pat = re.compile(r'"(?:[^"\\]|\\.)*"|\'(?:[^\'\\]|\\.)\'|\{|\}|\bimpl(?:<[^{]*?>)?\s+([^{]*)\{|(\bpub\s+)?\bfn\s+(\w+)')
    while True:
        m = pat.search(text, pos)
        if not m:
            return out
        pos = m.end()
        t = m.group(0)
        if m.group(1) is not None:
            if depth == 0:
                head = m.group(1).strip()
                trait = " for " in head
                owner = re.match(r"\w+", head.split(" for ")[-1].strip()).group(0)
            depth += 1
        elif t == "{":
            depth += 1
        elif t == "}":
            depth -= 1
            if depth == 0:
                owner, trait = "", False
        elif m.group(3) and depth == (1 if owner else 0):
            i, d = pos, 0
            while i < len(text):                                     # to the body, the next declaration or the end of the block
                c = text[i]
                if c in "([":
                    d += 1
                elif c in ")]":
                    d -= 1
                elif d == 0 and (c in "{}\n" or text.startswith("  fn ", i) or text.startswith("\tfn ", i)):
                    break
                i += 1
            if not pub or m.group(2) or trait:
                out[(owner, m.group(3))] = plain(text[m.start(3):i])
            pos = i


def types(text, pub):
    out = {}
    for m in re.finditer(r"(\bpub\s+)?\b(struct|enum)\s+(\w+)\s*(?:<[^>]*>)?\s*(\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\})?", re.sub(r"@\w+(\([^)]*\))?\s*", "", bare(text))):
        if pub and not m.group(1):
            continue
        body = m.group(4) or "{}"
        if m.group(2) == "enum":
            parts = [x.strip() for x in body[1:-1].split(",") if x.strip()]
        else:
            lines = pieces(body[1:-1])
            parts = [re.sub(r"^pub\s+", "", x.strip()) for x in lines if x.strip() and (not pub or x.strip().startswith("pub "))]
        out[m.group(3)] = [plain(re.sub(r"\binvariant\b.*", "", x)) for x in parts if not x.startswith("invariant")]
    return out


def declared():
    """module -> text of its part of the declarations"""
    out, now = {}, None
    for f in sorted(glob.glob(os.path.join(ROOT, "spec/api/*.rush"))):
        for line in open(f, encoding="utf-8"):
            g = re.match(r"// module ([\w.]+):", line)
            if g:
                now = g.group(1)
            out[now] = out.get(now, "") + line
    core = out.get("core", "")
    a = core.index("struct Duration")
    out["duration"] = core[a:core.index("\n}", a) + 3]
    return out


def main():
    want, bad = declared(), 0
    names = sys.argv[1:] or [m for m in FILES if os.path.exists(os.path.join(ROOT, "std", FILES[m] + ".rush"))]
    count = 0
    for m in names:
        text = open(os.path.join(ROOT, "std", FILES[m] + ".rush"), encoding="utf-8").read()
        text = text[:text.index("\ntest \"")] if "\ntest \"" in text else text
        a, b = functions(want[m], False), functions(text, True)
        b = {k: v for k, v in b.items() if k in a or k[1] not in ("show", "cmp", "add", "sub", "mul", "div", "next", "eq", "hash")}
        for k in sorted(set(a) | set(b)):
            count += 1
            x = ".".join(p for p in (m,) + k if p)
            if k not in b:
                bad += 1
                print("%s: missing: %s" % (x, a[k]))
            elif k not in a:
                bad += 1
                print("%s: public, but not in the contract: %s" % (x, b[k]))
            elif a[k] != b[k]:
                bad += 1
                print("%s\n  contract %s\n  here     %s" % (x, a[k], b[k]))
        a, b = types(want[m], False), types(text, True)
        for k in sorted(set(a) | set(b)):
            count += 1
            if k not in b or k not in a or a[k] != b[k]:
                bad += 1
                print("%s.%s: contract %s, here %s" % (m, k, a.get(k), b.get(k)))
    print("contract: %d declarations of %d modules, %d differ" % (count, len(names), bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
