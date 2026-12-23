"""look.py SEED [INDEX]   shows the holes that one file of functions gives"""
import sys
from fuzz import *


def main():
    seed = int(sys.argv[1])
    stat, found = new_stat(), []
    round_(seed, 30, stat, found, {})
    for n, (tag, what, key, inp, text, fns) in enumerate(found):
        if len(sys.argv) > 2 and int(sys.argv[2]) != n: continue
        line = key[0]
        f = next(f for f in fns if f["line"] <= line <= f["last"])
        need, todo = {f["name"]}, [f]
        while todo:
            for c in calls(todo.pop()):
                if c not in need:
                    need.add(c)
                    todo.append(next(q for q in fns if q["name"] == c))
        print("== %d: %s: %s %s   input %r" % (n, what, key[1], key[2], inp))
        ls = text.split("\n")
        for q in fns:
            if q["name"] in need:
                for i in range(q["line"], q["last"] + 1): print(ls[i - 1] + ("        <=======" if i == line else ""))
    for c in stat.get("crashes", []): print("crash", c[0])


main()
