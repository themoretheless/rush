"""The reference model of the language tests: python3 tests/lang/tools/model FILE [--test] [--debug] [--asks]

It was written from the specification alone and shares nothing with the compiler. Its answer is no proof: it is the
second opinion on every expectation that was derived by hand.

Status: 0, 1 (main returned an error, a test failed), 101 (a trap), 2 (rejected), 3 (the specification does not decide
this program), 70 (the model itself is wrong or gives up).
"""
import os
import re
import sys
import threading
import traceback

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lexer import Ask, Reject  # noqa: E402
from values import KINDS, Trap  # noqa: E402


def load(path):
    if not path.endswith("main.rush"):
        return {os.path.basename(path)[:-5]: open(path, encoding="utf-8").read()}
    top = os.path.dirname(os.path.abspath(path))
    out = {"main": open(path, encoding="utf-8").read()}
    for d, _, fs in sorted(os.walk(top)):
        for f in sorted(fs):
            p = os.path.join(d, f)
            if f.endswith(".rush") and p != os.path.abspath(path):
                out[os.path.relpath(p, top)[:-5].replace(os.sep, ".")] = open(p, encoding="utf-8").read()
    return out


def watch(limit=1 << 30):
    """Ends the process when it has more than a gigabyte: a program under test must not take the memory of the machine."""
    import resource
    import threading
    import time
    unit = 1 if sys.platform == "darwin" else 1024

    def look():
        while True:
            if resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * unit > limit:
                sys.stderr.write("the model gives up: more than %d MB\n" % (limit >> 20))
                sys.stderr.flush()
                os._exit(70)
            time.sleep(0.1)
    threading.Thread(target=look, daemon=True).start()


def library(files):
    """std/geom for a program that names one of its declarations, which are known everywhere (9.1), and has none of its own."""
    p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../../std/geom.rush")
    if not os.path.exists(p) or "geom" in files:
        return {}
    geom, text = open(p, encoding="utf-8").read(), "\n".join(files.values())
    text = re.sub(r"//[^\n]*", "", text)
    names = set(re.findall(r"pub (?:struct|fn|const) (\w+)", "\n".join(l for l in geom.split("\n") if not l.startswith(" "))))
    own = set(re.findall(r"\b(?:struct|enum|fn|const|trait|type) (\w+)", text))
    return {"geom": geom} if (names - own) & set(re.findall(r"\w+", text)) else {}


def go(argv):
    watch()
    from interp import Interp
    flags = [a for a in argv if a.startswith("--")]
    path = [a for a in argv if not a.startswith("--")][0]
    m, status = None, 70
    name = os.path.basename(path)
    tail = []
    try:
        files = load(path)
        m = Interp(files, lib=library(files), debug="--test" in flags or "--debug" in flags, strict="--other-names" not in flags)       # 4.3: only rush test runs clauses with loops
        status = m.run(tests="--test" in flags)
        m.lib.finish(None, 0)
    except Reject as e:
        tail = ["%s:%d:%d: %s: %s" % (name, e.line, e.col, e.code, e.msg)]
        status = 2
    except Trap as e:
        tail = ["error: %s" % e.msg, "  --> %s:%d" % (name, e.line), "   = kind %s" % KINDS[e.kind]]
        tail += ["  called from %s" % c for c in getattr(e, "calls", [])[:20]]
        status = 101
    except Ask as e:
        tail = ["%s: %s" % (name, e)]
        status = 3
    except Exception:
        tail = [traceback.format_exc()]
        status = 70
    if m is not None:
        m.lib.shut()
        sys.stdout.write(m.out.text())
        sys.stderr.write(m.err.text())
        if "--asks" in flags:
            for l, s in m.asks:
                sys.stderr.write("ask %s:%d: %s\n" % (name, l, s))
        if "--odd" in flags:
            for l, s in m.lib.odds:
                sys.stderr.write("odd %s:%d: %s\n" % (path, l, s))
    sys.stderr.write("".join(x + "\n" for x in tail))
    sys.stdout.flush()
    sys.stderr.flush()
    os._exit(status)


if __name__ == "__main__":
    sys.setrecursionlimit(20000)
    threading.stack_size(256 << 20)
    t = threading.Thread(target=go, args=(sys.argv[1:],))
    t.start()
    t.join()
