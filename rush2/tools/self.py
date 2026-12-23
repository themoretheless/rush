"""self.py OUT FILE.r...   the files of the compiler as a package of Rush 2: OUT/NAME.rush, the last file becomes main.rush

The sources are written in the part of the language that both versions read. What differs in the text: a buffer is made by
i64_new(n), u8_new(n) instead of a call of its type, and s[i] of a text is a byte: str_at(s, i). host1.r stands aside for
compiler/self/host2.rush in the library, which has the same functions."""
import os, re, sys
out, files = sys.argv[1], sys.argv[2:]
os.makedirs(out, exist_ok=True)
if any(f.endswith(".rush") for f in os.listdir(out)): sys.exit("self.py: %s holds a package already, name a new folder" % out)

def code(t):                                             # pieces: text outside and inside of quotes and comments
    return re.split(r'("(?:[^"\n])*"|//[^\n]*)', t)

def close(t, i):                                         # the ] of the [ at i
    n = 0
    while i < len(t):
        n += (t[i] == "[") - (t[i] == "]")
        if n == 0: return i
        i += 1

def over(a, b): return a == b or a.startswith(b + ".") or b.startswith(a + ".")

def mixes(t):                                            # x * 6364136223846793005: such a factor stands in a hash only, and wraps
    return re.sub(r" \* (?=\d{12,}\b)", " *% ", t)

def late(t):
    """f(g, h(mut g)): Rush 1 gives f the g that h has left, Rush 2 the value from before. Arguments are taken in the order in which they
    are written, so g goes behind the others, by its name: f(x: h(mut g), g: g)"""
    end = len(t)
    while True:
        b = bare(t)
        for m in reversed(list(re.finditer(r"(?<![\w.])(\w+)\(", b[:end]))):
            ps = PARAMS.get(m[1])
            if not ps or b[:m.start()].endswith("fn "): continue
            args, e = split(b, m.end() - 1)
            if len(args) != len(ps): continue
            words = [t[x:y].strip() for x, y in args]; plain = [b[x:y].strip() for x, y in args]
            back = []
            for i, a in enumerate(plain):
                if ps[i][1] in ("int", "bool", "str") or not re.fullmatch(r"[A-Za-z_][\w.]*", a): continue
                if any(over(a, c) for x in plain[i + 1:] for c in re.findall(r"\bmut ([\w.]+)", x)): back.append(i)
            if back:
                k = back[0]
                order = list(range(k)) + [i for i in range(k, len(ps)) if i not in back] + back
                new = ", ".join(words[i] if i < k else ps[i][0] + ": " + words[i] for i in order)
                t = t[:m.end()] + new + t[e:]
                end = m.start()
                break
        else: break
    end = len(t)
    while True:                                          # g.t.d[h(mut g)] is read behind h: at_late(h(mut g), g.t.d)
        b = bare(t)
        for m in reversed(list(re.finditer(r"(?<![\w.])([A-Za-z_][\w.]*)\[", b[:end]))):
            e = close(b, m.end() - 1)
            if re.match(r" [-+*]?= ", b[e + 1:]): continue             # a place is looked up last anyway
            if any(over(m[1], c) for c in re.findall(r"\bmut ([\w.]+)", b[m.end():e])):
                t = t[:m.start()] + "at_late(" + t[m.end():e] + ", " + m[1] + ")" + t[e + 1:]
                end = m.start()
                break
        else: return t

TEXTS = set()                                             # functions that give a text
def texts(fn):
    names = set(re.findall(r"(?:let|mut) (\w+) = (?:%s)\(" % "|".join(sorted(TEXTS | {"io_arg"})), fn)) | set(re.findall(r"(?<![\w.])(\w+): str\b", fn)) | set(re.findall(r"(?:let|mut) (\w+) = (?:io_arg\(|\")", fn))
    fn = re.sub(r"\bio_arg\((\w+)\)\[(\w+)\]", r"str_at(io_arg(\1), \2)", fn)
    # let next = if … { io_arg(i) } else { "" }, let s = t for a text t
    names |= set(re.findall(r"(?:let|mut) (\w+) = if [^\n]*(?:\{ io_arg\(|\{ \")", fn))
    for m in re.finditer(r"(?:let|mut) (\w+) = (\w+)\b(?=\s*(?:\n|;))", fn):
        if m[2] in names: names.add(m[1])
    for n in names:
        i = 0
        while True:
            m = re.compile(r"(?<![\w.])%s\[" % re.escape(n)).search(fn, i)
            if not m: break
            e = close(fn, m.end() - 1)
            fn = fn[:m.start()] + "str_at(" + n + ", " + fn[m.end():e] + ")" + fn[e + 1:]
            i = m.end()
    return fn

def bare(t):                                             # the same length, with blanks for texts and comments
    return "".join(x if n % 2 == 0 else re.sub(r"[^\n]", " ", x) for n, x in enumerate(code(t)))

def split(t, i):                                         # the arguments behind the ( at i: [(start, end)], and the position of )
    n, args, start = 0, [], i + 1
    while i < len(t):
        c = t[i]
        if c in "([{": n += 1
        elif c in ")]}":
            n -= 1
            if n == 0:
                if i > start: args.append((start, i))
                return args, i
        elif c == "," and n == 1: args.append((start, i)); start = i + 1
        i += 1

PARAMS = {}                                              # function: [(name of the parameter, type)]
CHANGES = {}                                             # function: which parameters are mut
def heads(t):
    t = bare(t)
    TEXTS.update(re.findall(r"(?m)^fn (\w+)\([^)]*\) -> str\b", t))
    for m in re.finditer(r"(?m)^\s*(?:pub )?fn (\w+)\(", t):
        args, _ = split(t, m.end() - 1)
        which = [i for i, (a, b) in enumerate(args) if t[a:b].strip().startswith("mut ")]
        PARAMS[m[1]] = [re.match(r"\s*(?:mut )?(\w+): *(\w+)", t[a:b]).groups() for a, b in args if ":" in t[a:b]]
        if which: CHANGES[m[1]] = which

def calls(t):                                            # a parameter that a function changes is marked at the call
    places, whole, t = [], t, bare(t)
    for m in re.finditer(r"(?<![\w.])(\w+)\(", t):
        if m[1] not in CHANGES or t[:m.start()].endswith("fn "): continue
        args, _ = split(t, m.end() - 1)
        for i in CHANGES[m[1]]:
            if i < len(args):
                a, b = args[i]
                while t[a] in " \n": a += 1
                if re.fullmatch(r"[\w.\[\]]+", t[a:b].strip()): places.append(a)
    for a in sorted(set(places), reverse=True): whole = whole[:a] + "mut " + whole[a:]
    return whole

def wraps():                                             # compiler/self/wraps.txt: {file: [(text, new text) or (function, None)]}
    r = {}
    for l in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../compiler/self/wraps.txt")):
        if l[0] == "#" or not l.strip(): continue
        p = l.rstrip("\n").split(" | ")
        to = r.setdefault(p[0].strip(), [])
        if p[1].startswith("fn "): to += [(n, None) for n in p[1].split()[1:]]
        elif p[1].startswith("in "): to.append((p[1][3:], 0))
        elif p[1].startswith("all "): to.append((p[1][4:], (p[2],)))
        else: to.append((p[1], p[2]))
    return r

def wrap_in(t, name):                                    # every sum between the parentheses of calls of this function
    b = bare(t)
    for m in reversed(list(re.finditer(r"(?<!fn )(?<![\w.])%s\(" % name, b))):
        _, e = split(b, m.end() - 1)
        t = t[:m.end()] + re.sub(r" ([-+*]) (?!=)", r" \1% ", t[m.end():e]) + t[e:]
    return t

def wrap_all(t, name):                                   # every sum of the function
    m = re.search(r"(?m)^fn %s\(" % name, t)
    if not m: sys.exit("no function %s, see compiler/self/wraps.txt" % name)
    e = re.compile(r"(?m)^(?=fn )").search(t, m.end())
    e = e.start() if e else len(t)
    p = code(t[m.start():e])
    for i in range(0, len(p), 2): p[i] = re.sub(r" ([-+*]) (?!=)", r" \1% ", p[i])
    return t[:m.start()] + "".join(p) + t[e:]
WRAPS = wraps()
INSIDE = os.path.isdir(os.path.join(out, "inside"))     # tools/self.sh has put the runtime and the library there
if INSIDE: open(os.path.join(out, "inside.rush"), "w").write(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../compiler/self/inside.rush")).read())
OWN = re.findall(r"(?m)^(?:@inline )?pub fn (\w+)", open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../compiler/self/host2.rush")).read())

for f in files: heads(open(f).read())
for k, f in enumerate(files):
    name = os.path.basename(f)
    t = open(f).read()
    if name == "host1.r": t = t[t.index("struct Host"):]
    for f2 in OWN + (["back_inside"] if INSIDE else []): t = re.sub(r"(?m)^fn %s\((?:.*\}\n|.*\n(?:    .*\n)*\}\n)" % f2, "", t)
    for a, b in WRAPS.get(name, []):
        if b is None: t = wrap_all(t, a); continue
        if b == 0: t = wrap_in(t, a); continue
        if isinstance(b, tuple): t = re.sub(r"(?<!\w)" + re.escape(a) + r"(?!\w)", b[0], t); continue
        if t.count(a) != 1: sys.exit("%s: `%s` stands there %d times, see compiler/self/wraps.txt" % (f, a, t.count(a)))
        t = t.replace(a, b)
    p = code(t)
    for i in range(0, len(p), 2): p[i] = re.sub(r"\b(i64|u8)_buf\(", r"\1_new(", p[i])
    t = "".join(p)
    t = "".join(texts(x) for x in re.split(r"(?m)^(?=fn )", t))
    open(os.path.join(out, "main.rush" if k == len(files) - 1 else name[:-2] + ".rush"), "w").write(late(calls(mixes(t))))
open(os.path.join(out, "rush.toml"), "w").close()
