#!/usr/bin/env python3
"""variant.py NAME [EDIT ...]   a copy of the prover with changes, built into build/NAME/tp

An edit is the name of an entry of MISTAKES: put in on purpose, the test has to find them.
"""
import os
import shutil
import limit
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.abspath(os.path.join(HERE, "..", "..", ".."))

# name: list of (file, old text, new text)
REPAIRS = {}
MISTAKES = {
    "call-mut": [("oblig_call.r", "    let old = ob_load(f, o, pl)\n    if old == 0 { return }\n", "    let old = ob_load(f, o, pl)\n    if old != 0 { return }\n")],
    "index-le": [("oblig_expr.r", "    let upper = f_lt(o.p, i, n)\n", "    let upper = f_le(o.p, i, n)\n")],
    "empty-loop": [("oblig_loop.r", "f_or(o.p, f_le(o.p, u, to), ob_eq(o, u, from))", "f_le(o.p, u, to)")],
    "scan-argument": [("oblig_loop.r", "        if f.ast.k.d[m] == N_MUT() { ob_scan_change(", "        if f.ast.k.d[m] == N_UNIT() { ob_scan_change(")],
    "scan-method": [("oblig_loop.r", "        if ob_changes_self(f, rnum(rf)) {\n", "        if ob_changes_self(f, rnum(rf)) && ob_fixed_run(f, o, n) {\n")],
    "scan-tuple": [("oblig_loop.r", "        for i in irange(0, list_len(f.ast, list)) { ob_scan_target(f, o, list_at(f.ast, list, i)) }\n        return\n    }\n    if f.ast.k.d[a] == N_NAME()",
                    "        for i in irange(0, 1) { ob_scan_target(f, o, list_at(f.ast, list, i)) }\n        return\n    }\n    if f.ast.k.d[a] == N_NAME()")],
    "continue-edge": [("oblig_loop.r", "    ob_next_round(o, q)\n    ob_edge(f, o, q, n)\n    o.x.dead = 1\n}", "    o.x.dead = 1\n}")],
    "break-join": [("oblig_loop.r", "    if leave { ob_leave(o, o.lp.join.d[q], 0, v) ; return }\n", "    if leave { o.x.dead = 1 ; return }\n")],
    "divide-up": [("oblig_num.r", "    mut up = ob_not_negative(o, a)\n", "    mut up = true\n")],
    "divide-min": [("oblig_num.r", "f_or(o.p, f_ne(o.p, b, t_int(o.p, 0 - 1)), f_gt(o.p, a, ob_lo(f, o, ty)))", "f_or(o.p, f_ne(o.p, b, t_int(o.p, 0 - 1)), f_ge(o.p, a, ob_lo(f, o, ty)))")],
    "pop-empty": [("oblig_know.r", "t_sub(o.p, n, t_truth(o.p, some))", "t_sub(o.p, n, one)")],
    "truncate-grows": [("oblig_know.r", "t_max(o.p, zero, t_min(o.p, n, ob_term(f, o, b)))", "t_max(o.p, zero, ob_term(f, o, b))")],
    "slice-end": [("oblig_expr.r", "    if b != 0 { x = f_and(o.p, x, f_le(o.p, to, size)) }\n", "")],
    "slice-order": [("oblig_expr.r", "f_and(o.p, f_le(o.p, zero, from), f_le(o.p, from, to))", "f_le(o.p, zero, from)")],
    "wrap-never": [("oblig_num.r", "    if ob_sure(o, fits) { return t }\n", "    if o.x.nq == 0 { return t }\n")],
    "range-inclusive": [("oblig_loop.r", "        if f.ast.c.d[s] == 1 { to = t_add(o.p, to, t_int(o.p, 1)) }\n        ob_counted", "        ob_counted")],
    "merge-first": [("oblig.r", "        v = ob_pick(f, o, o.j.xg.d[x], ob_way_value(o, x, slot), v)\n    }\n    return v\n}\n\nfn ob_joined", "        v = ob_way_value(o, x, slot)\n    }\n    return v\n}\n\nfn ob_joined")],
    "learned-always": [("oblig.r", "        ob_fact_if(o, f_and(o.p, g, o.fc.g.d[y]), o.fc.f.d[y])\n", "        ob_fact_if(o, o.fc.g.d[y], o.fc.f.d[y])\n")],
    "early-return": [("oblig.r", "        if n == 2 { if o.j.xg.d[o.j.last.d[j]] == f_not(o.p, o.j.xg.d[first]) { return } }\n        mut one = f_false(o.p)\n        e = first\n", "        mut one = f_false(o.p)\n        e = if n > 2 { o.j.xnext.d[first] } else { first }\n")],
    "or-second": [("oblig_expr.r", "    let need = if both { c } else { f_not(o.p, c) }\n", "    let need = c\n")],
    "old-now": [("oblig_expr.r", "", "")],
    "ensures-unkept": [("oblig_call.r", "    if s == SM_DONE() { return outcome(o, e, GO_ENSURES()) == OUT_PROVED() }\n", "    if s == SM_DONE() { return true }\n")],
    "update-order": [("oblig_stmt.r", "    let old = if moves { ob_fresh(o, ty, 0) } else { ob_load(f, o, pl) }\n", "    let old = ob_load(f, o, pl)\n    if moves && false { return }\n")],
    "totals-limits": [("oblig_loop.r", "    ob_total_heads(f, o, q)\n    ob_fact(o, 0 - 1 - q)\n", "    ob_fact(o, 0 - 1 - q)\n")],
    "convert-limit": [("oblig_num.r", "    if !high { r = f_and(o.p, r, f_le(o.p, t, hi)) }\n", "    if !high { r = f_and(o.p, r, f_le(o.p, t, t_add(o.p, hi, t_int(o.p, 1)))) }\n")],
    "abs-of-limit": [("oblig_num.r", "    if l == 0 { r = f_le(o.p, lo, t) } else { if f_le(o.p, lo, l) != yes { r = f_le(o.p, lo, t) } }\n", "    if l == 0 { r = f_le(o.p, lo, t) }\n")],
    "store-forgets": [("oblig_know.r", "        ob_save(f, o, pl, ob_store(f, o, ob_store(f, o, x, i, vj), j, vi))\n", "        ob_save(f, o, pl, ob_store(f, o, x, i, vj))\n")],
    "while-exit": [("oblig_loop.r", "    o.lp.join.d[q] = j\n    ob_way(o, j, f_not(o.p, c))\n    ob_exit(o, j, 0, 0)\n    ob_way(o, j, c)\n    ob_turn(f, o, q, f.ast.c.d[n])\n", "    o.lp.join.d[q] = j\n    ob_way(o, j, c)\n    ob_turn(f, o, q, f.ast.c.d[n])\n    ob_way(o, j, f_not(o.p, c))\n    ob_exit(o, j, 0, 0)\n    o.j.first.d[j] = o.j.last.d[j]\n    o.j.count.d[j] = 1\n")],
    "requires-free": [("oblig_call.r", "                    if o.x.quiet == 0 { known = ob_register(f, o, n, GO_REQUIRES(), whole, n, c, 0) }\n", "                    if o.x.quiet == 0 { known = ob_register(f, o, n, GO_REQUIRES(), f_true(o.p), n, c, 0) }\n")],
}
del MISTAKES["old-now"]



def build(name, edits, quiet=False):
    """The compiler folder once more with the mistakes, below build/; the answer is the tool."""
    d = os.path.join(SRC, "build", "mistake")
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    shutil.copytree(os.path.join(SRC, "compiler"), os.path.join(d, "compiler"))
    shutil.copytree(os.path.join(SRC, "tools"), os.path.join(d, "tools"))
    for e in edits:
        for file, old, new in REPAIRS.get(e) or MISTAKES[e]:
            p = os.path.join(d, "compiler", file)
            t = open(p).read()
            if t.count(old) != 1: raise Exception("%s: %d places in %s for\n%s" % (e, t.count(old), file, old))
            open(p, "w").write(t.replace(old, new))
    status, out, err = limit.run(["nice", "-n", "15", "env", "NODBG=1", "RUSH1=" + os.environ.get("RUSH1", os.path.abspath(os.path.join(SRC, "..", "..", "seed"))), "sh", "tools/build_prove.sh"], 300, cwd=d)
    tool = os.path.join(d, "build", "tool_prove")
    if not os.path.exists(tool): raise Exception("%s is not built:\n%s" % (name, (out + err)[:3000]))
    if not quiet: print(tool)
    return tool


if __name__ == "__main__":
    build(sys.argv[1], sys.argv[2:])
