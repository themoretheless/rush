"""self_order.py FILE.r...   places that mean something else in Rush 2 because an argument is a value there:

  f(g, h(g))   where h changes g: Rush 1 gives f the g that h has left, Rush 2 the one from before (spec 1.5, arguments as written)
  g.t.d[h(g)]  the same with the table that is indexed

Such a call is written in two statements. Prints file:line: text; the exit status is their number, at most 100."""
import os, re, sys
sys.argv, argv = [sys.argv[0], "/dev/null/none"], sys.argv
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
src = open(os.path.join(sys.path[0], "self.py")).read()
exec(src[src.index("def code("):src.index("def texts(")] if src.index("def code(") < src.index("def texts(") else "", globals())
exec(src[src.index("def bare("):src.index("def calls(")], globals())
files = argv[1:]
for f in files: heads(open(f).read())
bad = 0
def changed(t):                                          # roots of what the calls in t change
    r = set()
    for m in re.finditer(r"(?<![\w.])(\w+)\(", t):
        if m[1] in CHANGES:
            args, _ = split(t, m.end() - 1)
            for i in CHANGES[m[1]]:
                if i < len(args):
                    p = re.match(r"\s*([\w.]+)", t[args[i][0]:args[i][1]])
                    if p: r.add(p[1])
    return r
def over(a, b): return a == b or a.startswith(b + ".") or b.startswith(a + ".")
for f in files:
    whole = open(f).read(); t = bare(whole)
    for m in re.finditer(r"(?<![\w.])(\w+)\(", t):
        if t[:m.start()].endswith("fn ") or m[1] in ("if", "while", "return"): continue
        s = split(t, m.end() - 1)
        if not s: continue
        args = [t[a:b].strip() for a, b in s[0]]
        for i, a in enumerate(args):
            # what the function changes is looked up when the call begins, behind all arguments
            if i in CHANGES.get(m[1], []) or not re.fullmatch(r"[A-Za-z_][\w.]*", a): continue
            for b in args[i + 1:]:
                if any(over(a, c) for c in changed(b)):
                    n = t.count("\n", 0, m.start()); bad += 1
                    print("%s:%d: %s" % (f, n + 1, whole.split("\n")[n].strip()[:190])); break
            else: continue
            break
    for m in re.finditer(r"([A-Za-z_][\w.]*)\.\w+\[", t):
        n, i = 0, m.end() - 1
        while True:
            n += (t[i] == "[") - (t[i] == "]")
            if n == 0: break
            i += 1
        if any(over(m[1], c) for c in changed(t[m.end():i])):
            n = t.count("\n", 0, m.start()); bad += 1
            print("%s:%d: [] %s" % (f, n + 1, whole.split("\n")[n].strip()[:190]))
print(bad, "places")
sys.exit(min(bad, 100))
