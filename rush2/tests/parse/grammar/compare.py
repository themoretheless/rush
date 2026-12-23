"""compare.py ASTTEST [COUNT] [SEED]   the parser against the grammar of spec/01-syntax.md

new_grammar.py is that grammar for engine.py, which finds every reading of a text. Programs with exactly one reading, written by hand
(cases.py) and at random (fuzz.py), have to pass the parser without an error and without being taken for another language."""
import os, random, re, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cases, fuzz
from lexer import LexError
from run_new import read

ASTTEST = os.path.abspath(sys.argv[1])
COUNT = int(sys.argv[2]) if len(sys.argv) > 2 else 300
SEED = int(sys.argv[3]) if len(sys.argv) > 3 else 1
WRAP = {"type": "let x: %s = y", "expr": "let x = %s", "stmt": "%s", "stmts": "%s", "file": "%s", "pattern": "match x { %s => 1 }"}
# two .. in one run, let beside ||, par beside strict: the grammar allows them, a rule of its own forbids them
# ; at a line end, parentheses around a condition, -> (), x as T, 5.seconds: allowed and repaired
FINE = {"E0139", "E0342", "E0138", "N503", "N504", "N511", "N520", "N521", "N525"}
FAILS = {"propagation with a space"}                 # c ? a : b is read as another language's choice

def messages(text):
    with tempfile.NamedTemporaryFile("w", suffix=".rush", delete=False) as f: f.write(text)
    try: r = subprocess.run([ASTTEST, f.name, "tree"], stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace", timeout=20)
    finally: os.unlink(f.name)
    if r.returncode: return ["status %d" % r.returncode]
    out = []
    for l in r.stdout.split("\n"):
        m = re.match(r"\d+:\d+ ([EN]\d+) ", l)
        if m and m[1] not in FINE or l.startswith("WRONG"): out.append(l)
    return out

bad = 0
def wrong(what, text, m):
    global bad
    bad += 1
    if bad <= 12: print("%s: %s\n    %r" % (what, " / ".join(m)[:200] or "accepted", text[:300]))

for where, rule, text in cases.FROM_SPEC + cases.ORDINARY:
    if where in ("6.4 quantised", "trait with a type"): continue          # `in` as a name; types in traits are gone since
    m = messages((WRAP[rule] % text if rule != "expr" else text).replace("…", "?"))
    if m: wrong(where, text, m)
for where, rule, text in cases.MUST_FAIL:
    if where not in FAILS and not messages(WRAP[rule] % text if rule != "expr" else text): wrong(where, text, [])

r = random.Random(SEED)
done = tries = 0
while done < COUNT and tries < 60 * COUNT:
    tries += 1
    rule = ("file", "expr", "pattern", "type")[tries % 4]
    out = []
    fuzz.gen(("rule", rule), r, 9, out)
    if not 2 <= len(out) <= 40: continue
    text = WRAP[rule] % fuzz.text(out, r, 0.3)
    try:
        if len(read(text, "file")[0]) != 1: continue
    except LexError: continue
    done += 1
    m = messages(text)
    if m: wrong("random " + rule, text, m)
print("grammar: %d programs, %d differences" % (done + len(cases.FROM_SPEC) + len(cases.ORDINARY), bad))
sys.exit(bad > 0)
