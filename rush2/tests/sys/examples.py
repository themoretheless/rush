#!/usr/bin/env python3
"""examples.py [MODULE...]   takes the examples out of the documentation comments of std/*.rush, a program for each.

They run on the reference model (onmodel.py) in a folder of their own; a program that says nothing and ends well is right.
Every public function has to have one: those without are listed.
"""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
FILES = {"duration": "core/duration", "wire": "http/wire"}          # the others are std/NAME.rush
MINE = ("duration", "path", "url", "civil", "wire", "time", "fs", "term", "env", "cli", "proc", "entropy", "log", "net", "http", "sql")


def file_of(name):
    return os.path.join(ROOT, "std", FILES.get(name, name) + ".rush")


def read(path):
    """(name, line, example or None) for each public function, structure and enum"""
    out, doc, now, line = [], [], None, 0
    owner, trait = "", False
    for i, l in enumerate(open(path, encoding="utf-8"), 1):
        s = l.strip()
        g = re.match(r"(?:pub )?(?:struct|enum) (\w+)|impl(?:<.*?>)? (?:\w+(?:<.*?>)? for )?(\w+)|(?:pub )?trait (\w+)", l)
        if g:
            owner = (g.group(1) or g.group(2) or g.group(3)) + "."
            trait = g.group(3) is not None
        if l.startswith("}"):
            owner, trait = "", False
        if s.startswith("///"):
            t = s[3:]
            t = t[1:] if t.startswith(" ") else t
            if t.strip() == "```":
                if now is None:
                    now, line = [], i + 1
                else:
                    doc.append((line, "\n".join(now)))
                    now = None
            elif now is not None:
                now.append(t)
            continue
        cut = re.match(r"(?:@\w+(?:\([^)]*\))? )+(?=pub )", s)               # attributes in front of the function
        if cut:
            l, s = l.replace(cut.group(), "", 1), s[cut.end():]
        g = re.match(r"pub (?:fn|struct|enum) (\w+)", s) or trait and re.match(r"fn (\w+).*\{", s)
        if g:
            nm = g.group(1)
            nm = nm if s.startswith(("pub struct", "pub enum")) or l.startswith("pub fn") else owner + nm
            out += [(nm, a, b) for a, b in doc] or [(nm, i, None)] * ("fn " in s)
        if s and not s.startswith("@"):
            doc = []
    return out


def one(job):
    mod, name, line, text = job
    d = tempfile.mkdtemp(prefix="rush-example-")
    f = os.path.join(d, "example.rush")
    open(f, "w", encoding="utf-8").write(text + "\n")
    try:
        r = subprocess.run([sys.executable, os.path.join(HERE, "onmodel.py"), f], cwd=d, stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
        bad = r.returncode != 0
        said = (r.stdout + r.stderr).decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        bad, said = True, "took more than a minute"
    subprocess.run(["rm", "-rf", d])
    return "%s.%s, line %d: %s" % (mod, name, line, said.strip()) if bad else None


def main():
    names = sys.argv[1:] or [m for m in MINE if os.path.exists(file_of(m))]
    jobs, bare = [], []
    for m in names:
        for name, line, text in read(file_of(m)):
            if text is None:
                bare.append("%s.%s" % (m, name))
            else:
                jobs.append((m, name, line, text))
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        bad = [x for x in ex.map(one, jobs) if x]
    for b in bad:
        print(b)
    if bare:
        print("without an example: " + ", ".join(bare))
    print("examples: %d ran, %d failed, %d public names have none" % (len(jobs), len(bad), len(bare)))
    return 1 if bad or bare else 0


if __name__ == "__main__":
    sys.exit(main())
