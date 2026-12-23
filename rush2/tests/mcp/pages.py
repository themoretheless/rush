#!/usr/bin/env python3
"""pages.py PROGRAM   every example of the pages about other languages and of the explanations of errors is compiled, and its tests run."""
import glob
import os
import re
import sys

from world import ROOT, World


def main():
    w = World(sys.argv[1], "pages")
    try:
        s = w.start(real=True, limit=90)
        for f in sorted(glob.glob(f"{ROOT}/agent/from/*.md")) + [f"{ROOT}/agent/diag.md", f"{ROOT}/agent/language.md"]:
            if not os.path.exists(f):
                continue
            text = open(f).read()
            for i, b in enumerate(re.findall(r"```rush\n(.*?)```", text, re.S)):
                r = s.run(b, wait_ms=80000)
                w.ok(f"{os.path.basename(f)} {i + 1}", r["status"] == "ok" and r.get("tests", {"failed": 0})["failed"] == 0 and "fixed" not in r, r)
            for i, b in enumerate(re.findall(r"```wrong (E\d+)\n(.*?)```", text, re.S)):
                r = s.run(b[1])
                w.ok(f"{os.path.basename(f)} {b[0]} is said", r["status"] == "rejected" and b[0] in [d["code"] for d in r["diags"]], r)
        for name in ("rust", "python", "swift", "typescript", "cpp", "cuda", "metal"):
            w.ok(f"rush://card/from/{name}", len(s.request("resources/read", {"uri": f"rush://card/from/{name}"})["contents"][0]["text"]) > 1000)
        w.ok("the end", s.close(20)[0] == 0)
    finally:
        bad = w.end()
    return bad


if __name__ == "__main__":
    sys.exit(main())
