#!/usr/bin/env python3
"""onmodel.py run FILE.rush          runs a program that uses modules of std/ on the reference model of the language
onmodel.py test FILE.rush...      runs the `test` blocks of files (a file std/NAME.rush too)
onmodel.py examples NAME...       runs the examples in the comments of std/NAME.rush: ```expression``` in a line, or lines between ``` and ```

For the libraries as long as the compiler does not run them, and as a second opinion afterwards. The model
(tests/lang/tools/model) knows the core; every module of std/ that the program or another module names is loaded as it
is written. A number of seconds after --time ends a program that hangs (default 60). Files stay below 100,000 steps of
a loop or so: the model is slow.
"""
import os
import re
import sys
import threading
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "tests/lang/tools/model"))
import interp  # noqa: E402
import lib  # noqa: E402
from lexer import Ask, Reject  # noqa: E402
from values import Trap  # noqa: E402

PLAIN = ("decimal.rush",)                # files of std/core that the model runs as they are; it brings the rest of the core itself
STD = {os.path.relpath(os.path.join(d, f), os.path.join(ROOT, "std"))[:-5].replace(os.sep, ".").removeprefix("core."): os.path.join(d, f)
       for d, _, fs in os.walk(os.path.join(ROOT, "std")) for f in fs if f.endswith(".rush") and (f in PLAIN or not d.endswith("core"))}


def needed(text, have=()):
    """The modules of std/ whose names stand in front of a point, and those that they need"""
    out, todo = dict(have), [text]
    while todo:
        s = re.sub(r"//[^\n]*", "", todo.pop())
        for w in set(re.findall(r"\b([a-z][a-z0-9_]*)\s*\.\s*[A-Za-z_]", s)):
            if w in STD and w not in out:
                out[w] = open(STD[w], encoding="utf-8").read()
                todo.append(out[w])
        for t in set(re.findall(r"\b([A-Za-z]\w*)\b", s)) & set(TYPES):         # a type is known without its module
            w = TYPES[t]
            if w not in out:
                out[w] = open(STD[w], encoding="utf-8").read()
                todo.append(out[w])
    return out


TYPES = {"Tensor": "tensor"} if "tensor" in STD else {}                      # declared in the core, its functions in std/tensor.rush
for _m, _p in STD.items():
    for _t in re.findall(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:pub )?(?:struct|enum|trait|type) (\w+)", open(_p, encoding="utf-8").read(), re.M):
        TYPES.setdefault(_t, _m)


def attempt(text, tests=False, name="main", mods=None):
    """None when the program ends well, or what went wrong"""
    m, bad = None, None
    try:
        mods = needed(text) if mods is None else mods
        mods = {k: v for k, v in mods.items() if k != name}
        interp.MODULES = set(interp.MODULES) - set(mods) - {name}
        m = interp.Interp(dict({name: text}, **mods) if name == "main" else dict({"main": ""}, **{name: text}, **mods), debug=tests)
        s = m.run(tests=name if tests and name in m.mods else tests)
        m.lib.finish(None, 0)
        bad = None if s == 0 else "status %d" % s
    except Reject as e:
        bad = "%d:%d: %s: %s" % (e.line, e.col, e.code, e.msg)
    except Trap as e:
        bad = "line %d: %s" % (e.line, e.msg)
        bad += "".join("\n  called from %s" % c for c in getattr(e, "calls", [])[:8])
    except Ask as e:
        bad = str(e)
    except Exception:
        bad = traceback.format_exc()[-2500:]
    if m is not None:
        for x in m.out + m.err:
            print(x)
        m.lib.shut()
    return bad


def examples(path):
    out, bare, block, start, had = [], [], None, 0, False
    for i, l in enumerate(open(path, encoding="utf-8"), 1):
        s = l.strip()
        if s.startswith("///"):
            t = s[3:].removeprefix(" ")
            if t.strip() == "```":
                if block is None:
                    block, start = [], i
                else:
                    out.append((start, "\n".join(block)))
                    block, had = None, True
            elif block is not None:
                block.append(t)
            for x in re.findall(r"```(.+?)```", t):
                *first, last = x.split("; ")
                out.append((i, "\n".join(first + ["assert " + last])))
                had = True
            continue
        g = re.match(r"\s*pub fn (\w+)", re.sub(r"@\w+(\([^)]*\))?\s*", "", l))
        if g and not had:
            bare.append(g.group(1))
        if s and not s.startswith("@"):
            had = False
    return out, bare


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    what, args = sys.argv[1], sys.argv[2:]
    if what == "run":
        bad = attempt(open(args[0], encoding="utf-8").read())
        if bad:
            print(bad)
        return bad is not None
    if what == "test":
        failed = 0
        for p in args:
            t = open(p, encoding="utf-8").read()
            n = os.path.basename(p)[:-5] if os.path.abspath(p).startswith(os.path.join(ROOT, "std") + os.sep) else "main"
            bad = attempt(t, True, n)
            if bad:
                failed += 1
                print("%s: %s" % (p, bad))
        print("tests: %d files, %d failed" % (len(args), failed))
        return failed > 0
    count = failed = 0
    for n in args:
        ex, bare = examples(STD[n])
        own = {n: open(STD[n], encoding="utf-8").read()}
        for line, text in ex:
            count += 1
            bad = attempt(text, mods=needed(text + "\n" + own[n], own))
            if bad:
                failed += 1
                print("std/%s.rush:%d: %s" % (n, line, bad))
        if bare:
            print("std/%s.rush: without an example: %s" % (n, ", ".join(bare)))
    print("examples: %d ran, %d failed" % (count, failed))
    return failed > 0 or count == 0


def go():
    try:
        s = int(main())
    except Exception:
        print(traceback.format_exc()[-2500:])
        s = 70
    sys.stdout.flush()
    os._exit(s)


if __name__ == "__main__":
    limit = 60
    if "--time" in sys.argv:
        i = sys.argv.index("--time")
        limit = float(sys.argv[i + 1])
        del sys.argv[i:i + 2]
    sys.setrecursionlimit(20000)
    threading.stack_size(256 << 20)
    t = threading.Thread(target=go, daemon=True)
    t.start()
    t.join(limit)
    print("no end after %g seconds" % limit)
    sys.stdout.flush()
    os._exit(75)
