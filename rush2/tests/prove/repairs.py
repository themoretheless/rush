#!/usr/bin/env python3
"""repairs.py [NAME...]   takes out one repair of a hole after the other; the programs of tests/prove/bad and ok have to notice each time

Every entry is a hole that existed. A hole whose repair can be taken out without a test that fails could come back."""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "fuzz"))
import variant  # noqa: E402
import limit  # noqa: E402

# name: (file, the repair, what stood there or would stand there without it)
OUT = {
    "equal elements": ("oblig_val.r", "ob_shape(f, o, e) != SH_INT() || ob_own_eq(f, o, e) { return f_and(", "ob_shape(f, o, e) != SH_INT() { return f_and("),
    "trait default": ("oblig_call.r", "    if r < 0 && open { r = ob_unknown_call(f, o, n, base, np, ty) }\n", ""),
    "converted error": ("oblig_expr.r", "ob_part_ty(f, o, rt, there) == ob_part_ty(f, o, o.v.ty.d[x], here) {", "here > 0 {"),
    "part of a variant": ("oblig_val.r", "    if at > 0 { for i in irange(at, min2(ob_variant_end(", "    if at < 0 { for i in irange(at, min2(ob_variant_end("),
    "late places": ("oblig_call.r", "    let late = k == RK_METHOD() && ", "    let late = false && "),
    "index before the place": ("oblig_expr.r", "    if ob_index_changes(f, o, n) { ob_before(f, o, n) }\n", ""),
    "names in patterns": ("oblig_loop.r", "    o.lp.s.cap = min2(cap, lev)\n", ""),
    "leaving with a total": ("oblig_stmt.r", "    ob_totals_leave(f, o, 0)\n", ""),
    "total that is a name": ("oblig_loop.r", "            if !found && o.lp.node.d[q] == o.tt.lp.d[i] {", "            if false && o.lp.node.d[q] == o.tt.lp.d[i] {"),
    "own equality": ("oblig_val.r", "found = s == SH_FLOAT() || ob_own_eq(f, o, t) || ", "found = s == SH_FLOAT() || "),
    "width of floats": ("oblig_val.r", "ob_args3(o, t_int(o.p, o.v.a.d[v] * 65536 + ty), x, y)", "ob_args3(o, t_int(o.p, o.v.a.d[v]), x, y)"),
    "numbers of types": ("oblig_expr.r", "ob_name(o, 0, 0, 0), t_int(o.p, 0), ob_hi(f, o, TY_INT()))", "ob_name(o, 0, 0, 0), t_int(o.p, 0), t_int(o.p, 1 << LEN_BITS()))"),
    "open promise in a prove fn": ("oblig.r", "    if x == f_true(o.p) { return }\n    o.x.softs = 1\n", "    if x == f_true(o.p) { return }\n    if o.x.strict != 0 && o.x.quiet == 0 { ob_fact(o, x) ; return }\n    o.x.softs = 1\n"),
    "shaky call": ("oblig_call.r", "    let shaky = o.x.cl != 0 && ob_shaky(f, o, base, np)\n", "    let shaky = false\n"),
    "circular lemma": ("oblig_call.r", "    en_call(f, o, n, a, d)\n", ""),
    "endless loop": ("oblig_loop.r", "    en_loop(f, o, q)\n", ""),
    "library body": ("oblig_call.r", "    if f.de.kind.d[d] == D_FN() && f.de.state.d[d] < 4 { ob_about(f, o, d) }\n", ""),
    "forgotten closure": ("oblig_loop.r", "        ob_escape(f, o, old)\n    }\n    o.lp.l.d[q] = pv_loop(o.p)\n", "    }\n    o.lp.l.d[q] = pv_loop(o.p)\n"),
    "search without end": ("prove_rows.r", "        p.a.now.d[a] = 0\n        p.a.stamp.d[a] = p.stamp\n    }\n    let v = mo_wish(p, a)\n", "    }\n    let v = mo_wish(p, a)\n"),
    "word of the trait": ("oblig_stmt.r", "    im_promises(f, o, d, n, v)\n", ""),
    "notrap": ("oblig_call.r", "    im_calm(f, o, n, d)\n", ""),
}


def differs(tool):
    """The first program of ok and bad that gives another answer than it says."""
    root = variant.SRC
    lib = ["std/core/" + x for x in sorted(os.listdir(os.path.join(root, "std", "core"))) if x.endswith(".rush")]
    for d in ("bad", "ok"):
        for x in sorted(os.listdir(os.path.join(HERE, d))):
            st, out, err = limit.run([tool, "-t", *lib, os.path.join(HERE, d, x)], 60, cwd=root)
            if st != 0 or not re.search(r", 0 differences", out): return "%s/%s" % (d, x)
    return None


def main():
    bad = 0
    start = differs(os.path.join(variant.SRC, "build", "tool_prove"))
    if start:
        print("repairs: the present state differs at", start)
        return 1
    names = sys.argv[1:] or list(OUT)
    for n in names:
        file, repair, without = OUT[n]
        variant.MISTAKES["repair"] = [(file, repair, without)]
        try: tool = variant.build("repair", ["repair"], True)
        except Exception as e:
            print("%-28s %s" % (n, str(e)[:300]))
            bad += 1
            continue
        x = differs(tool)
        if not x: bad += 1
        print("%-28s %s" % (n, "noticed by " + x if x else "NOBODY NOTICES"), flush=True)
    print("repairs: %d taken out, %d not noticed" % (len(names), bad))
    return 1 if bad else 0


if __name__ == "__main__": sys.exit(main())
