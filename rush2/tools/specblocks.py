#!/usr/bin/env python3
"""specblocks.py PARSER [FILE.md...]   reads every ```rush block of the specification with the parser of the compiler (build/asttest).

An example that the parser does not accept is a mistake of the text or of the parser. `…` stands for something left out."""
import glob
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
parser = sys.argv[1]
files = sys.argv[2:] or sorted(glob.glob(os.path.join(ROOT, "spec/*.md")))
blocks = bad = 0
with tempfile.TemporaryDirectory() as d:
    for f in files:
        s = open(f, encoding="utf-8").read()
        for m in re.finditer(r"^```rush\n(.*?)^```", s, re.M | re.S):
            blocks += 1
            line = s[:m.start(1)].count("\n")
            p = os.path.join(d, "block.rush")
            open(p, "w", encoding="utf-8").write(m.group(1).replace("…", ""))
            r = subprocess.run([parser, p, "text"], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=20)
            for e in re.findall(r"^error\[(\w+)\]: (.*)\n\s*--> [^:]*:(\d+):(\d+)", r.stdout, re.M):
                bad += 1
                print("%s:%d:%s: %s: %s" % (os.path.relpath(f, ROOT), line + int(e[2]), e[3], e[0], e[1]))
            if r.returncode:
                bad += 1
                print("%s:%d: the parser ends with status %d" % (os.path.relpath(f, ROOT), line + 1, r.returncode))
print("specification: %d blocks read, %d mistakes" % (blocks, bad))
sys.exit(1 if bad or not blocks else 0)
