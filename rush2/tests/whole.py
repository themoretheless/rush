#!/usr/bin/env python3
"""whole.py [NAME...]   whole programs as machine code: tests/programs and tests/models, each in a folder of its own

Every program runs with and without --copies and has to print the same both times; when tests/models/NAME.out exists, that. Its `test` blocks
run too. A program gets only the rights that stand here. Some are refused as they were written: then the message has to contain the repair.
RUSH = the compiler (default build/rush). One program at a time; RUSH_MEMORY_MB is 1024 unless it is set.
  right     ran as it should (or was refused with the expected message)
  waits     does not compile or run yet, for the reason that stands here; it counts as wrong as soon as it runs with another result
"""
import os
import re
import shutil
import subprocess
import sys

TOP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RUSH = os.path.abspath(os.environ.get("RUSH") or os.path.join(TOP, "build/rush"))
WORK = os.path.join(TOP, "build/whole")

ALLOW = {"a7": ["fs.write:averages.json"], "b7": ["fs.write:averages.json"], "a9": ["fs.write:triangle.ppm"], "b9": ["fs.write:triangle.ppm"],
         "c16": ["fs.write:weights.json"], "d18": ["fs.write:dups_sample/", "fs.write:dups.json"], "c18": ["fs.write:duplicates.json"],
         "d13": ["fs.write:phone_stand.stl", "fs.write:phone_stand.png", "fs.write:phone_stand.glb"],
         "1-cad": ["fs.write:bracket.stl", "fs.write:bracket.glb", "fs.write:bracket.png"]}
STATUS = {"d2": 101}                               # its author added up his own check wrongly: 22 instead of 21
REFUSED = {"a6": "MinHeap", "b6": "MinHeap", "a12": "softmax", "b12": "softmax",
           "c14": "`Camera` has no part `from`", "c17": "does not become an `ApiError`", "d14": "add_light", "d16": "`Rng` has no method `float`", "d17": "found `Method`"}
#          status 1 and this piece in the message
ONLY = {"2-game": "it opens a window", "3a-chat": "it needs the file of a model", "3b-train": "it needs a text and a long time", "5-api": "it needs a database and a port",
        "4-images": "it needs a folder of pictures", "6-search": "it needs its arguments", "7-compiler": "it starts clang", "8-agent": "it needs another server",
        "c15": "it needs the file of a model", "d15": "it needs the file of a model"}      # only check and tests


def run(args, cwd, limit=60):
    env = dict(os.environ, NO_COLOR="1", LC_ALL="C.UTF-8")
    env.setdefault("RUSH_MEMORY_MB", "1024")
    try:
        p = subprocess.run([RUSH] + args, cwd=cwd, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=limit)
        return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return "no end", "", ""


def first(err):
    return next((l for l in err.split("\n") if re.match(r"error|fatal|cannot", l)), err.strip().split("\n")[0])[:150]


def folder(name, path):
    d = os.path.join(WORK, name)
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    shutil.copy(path, d)
    return d


def judge(name, path):
    """What is wrong with this program, or None"""
    f = os.path.basename(path)
    text = open(path, encoding="utf-8").read()
    if re.search(r'^\s*test "', text, re.M):
        st, out, err = run(["test", f], folder(name, path), 120)
        if st != 0:
            return "its tests: status %s, %s" % (st, first(err + out))
    if name in ONLY:
        st, out, err = run(["check", f], folder(name, path))
        return None if st == 0 else "check: status %s, %s" % (st, first(err + out))
    want = path[:-5] + ".out"
    want = open(want, encoding="utf-8").read() if os.path.exists(want) else None
    seen = []
    for mode in ([], ["--copies"]):
        rights = [x for a in ALLOW.get(name, []) for x in ("--allow", a)]
        st, out, err = run(["run"] + mode + rights + [f], folder(name, path))
        how = " ".join(["run"] + mode)
        if name in REFUSED:
            if st != 1 or REFUSED[name] not in err:
                return "%s: it has to be refused with %r in the message; status %s, %s" % (how, REFUSED[name], st, first(err))
            continue
        if st != STATUS.get(name, 0):
            return "%s: status %s, %s" % (how, st, first(err))
        if want is not None and out != want:
            a, b = out.split("\n"), want.split("\n")
            i = next((i for i in range(max(len(a), len(b))) if a[i:i + 1] != b[i:i + 1]), 0)
            return "%s: line %d is %r, expected %r" % (how, i + 1, "".join(a[i:i + 1]), "".join(b[i:i + 1]))
        seen.append(out)
    return "with and without --copies it prints different lines" if len(set(seen)) > 1 else None


def main(names):
    waits = dict(l.rstrip("\n").split(" ", 1) for l in open(os.path.join(TOP, "tests/whole.waits"), encoding="utf-8") if l.strip() and l[0] != "#")
    ps = [(os.path.basename(p)[:-5], p) for d in ("programs", "models") for p in sorted(
        (os.path.join(TOP, "tests", d, f) for f in os.listdir(os.path.join(TOP, "tests", d)) if f.endswith(".rush")),
        key=lambda p: [int(x) if x.isdigit() else x for x in re.split(r"(\d+)", os.path.basename(p))])]
    right, wait, bad = 0, 0, 0
    for name, path in ps:
        if names and name not in names:
            continue
        why = judge(name, path)
        if why is None:
            right += 1
            if name in waits:
                print("%s is right now: take it out of tests/whole.waits" % name)
        elif name in waits and waits[name] in why:
            wait += 1
            print("waits  %-10s %s" % (name, why))
        else:
            bad += 1
            print("FAILED %-10s %s" % (name, why))
    print("whole: %d programs, %d passed, %d wait for the compiler, %d FAILED" % (right + wait + bad, right, wait, bad))
    return bad > 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
