import sys
import os; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lexer import lex, LexError, HARD, PUNCT
from engine import G, readings, show
from new_grammar import NEW
import cases

HARD2 = (HARD - {"None", "defer"}) | {"assert", "spawn"}
PUNCT2 = [p for p in PUNCT if p not in (">>", ">=", ">>=")]
g = G(NEW)
ALL = set(g.rules)


def tokens(text):
    toks = lex(text, HARD2, PUNCT2)
    stack = []
    for t in toks:                      # the innermost open bracket ( or [ : line ends do not count
        if t.k == "P" and t.t in ")]}" and stack:
            stack.pop()
        if stack and stack[-1] in "([":
            t.nl = False
        if t.k == "P" and t.t in "([{":
            stack.append(t.t)
    for t, n in zip(toks, toks[1:]):    # - * & | at the start of a line with a blank behind them are binary operators: the line above goes on
        if t.nl and t.k == "P" and t.t in ("-", "*", "&", "|") and (n.sp or n.nl):
            t.nl = False
    return toks


def holes(toks):
    for t in toks:
        if t.k == "FSTRING":
            for p in t.parts:
                if not isinstance(p, str):
                    from lexer import Tok
                    yield p[0] + [Tok("END", "<end>", True, True, 0)]
                    yield from holes(p[0])


def read(text, rule):
    toks = tokens(text)
    trees, msg = readings(g, toks, "file" if rule == "stmts" else rule)
    for h in holes(toks):
        t2, m2 = readings(g, h, "expr")
        if len(t2) != 1:
            return t2, "in a hole: " + m2
    return trees, msg


if __name__ == "__main__":
    total = {"one": 0, "several": 0, "none": 0}
    lists = [("FROM_SPEC", cases.FROM_SPEC)] + ([("ORDINARY", cases.ORDINARY), ("MUST_FAIL", cases.MUST_FAIL)] if hasattr(cases, "ORDINARY") else [])
    for name, lst in lists:
        cnt = {"one": 0, "several": 0, "none": 0}
        for where, rule, text in lst:
            try:
                trees, msg = read(text, rule)
            except LexError as e:
                trees, msg = [], "lexer: %s" % e
            k = "none" if not trees else "one" if len(trees) == 1 else "several"
            cnt[k] += 1
            good = (k == "none") if name == "MUST_FAIL" else (k == "one")
            if not good or "-v" in sys.argv:
                print("%-8s %-30s %s" % (k, where, msg if k == "none" else ""))
                if k != "none":
                    for t in trees[:3]:
                        print("      ", show(t)[:400])
                    if len(trees) > 1:
                        a, b = show(trees[0], ALL), show(trees[1], ALL)
                        i = next((j for j in range(min(len(a), len(b))) if a[j] != b[j]), 0)
                        print("       differ: ", a[max(0, i - 60):i + 80], "\n            and:", b[max(0, i - 60):i + 80])
        print(name, cnt)
