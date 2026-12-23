#!/usr/bin/env python3
"""strength.py SEED [NAME ...]   puts each mistake into a copy of the prover and counts the functions until the test finds it"""
import sys
import tool
import variant
from fuzz import *


def main():
    seed = int(sys.argv[1])
    repairs = [r for r in variant.REPAIRS]
    names_ = sys.argv[2:] or list(variant.MISTAKES)
    rounds = int(os.environ.get("ROUNDS", "20"))
    for m in names_:
        try: tool.BIN = variant.build("mistake", repairs + [m], True)
        except Exception as e:
            print("%-16s %s" % (m, str(e)[:600]))
            continue
        stat, found = new_stat(), []
        t, k = time.time(), 0
        while k < rounds and not found and not stat["crash"]:
            round_(seed * 100000 + k, 30, stat, found, {})
            k += 1
        if found:
            tag, what, key, inp, text, fns = found[0]
            print("%-16s found after %5d functions, %5.1f s: %s: %s %s" % (m, stat["functions"], time.time() - t, what, key[1], key[2]), flush=True)
        else: print("%-16s %s after %d functions, %.1f s" % (m, "CRASH" if stat["crash"] else "NOT FOUND", stat["functions"], time.time() - t), flush=True)


main()
