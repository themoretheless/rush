#!/usr/bin/env python3
"""Views of a local that a function gives back: every function of the library that gives a view, once and twice in a row, as the result itself
and inside of a structure, list, option or tuple, from a local, a changed local, a branch, through a second function, and from an owner that changes later.

  python3 tests/flow/views.py [PART/OF] [-n] [-k]       env RUSH = the compiler (build/rush); -n without machine code, -k keeps what fails

Each case is computed twice, in a function that ends and in main where the owner lives on; both lines have to be equal. It runs in the
interpreter, which knows memory that was given back, and as machine code, with copies and with the answers of the memory analysis."""
import itertools, os, re, subprocess, sys, tempfile

RUSH = os.path.abspath(os.environ.get("RUSH", "build/rush"))
part = next((a for a in sys.argv[1:] if "/" in a), "0/1").split("/")
P, N = int(part[0]), int(part[1])

TEXT = {  # str -> str
    "trim": "{}.trim()", "trim_start": "{}.trim_start()", "trim_end": "{}.trim_end()", "from": "{}[2..]", "to": "{}[..6]", "slice": "{}.slice(1, 7)",
    "split": "({}.split(\"a\").collect().last() ?? \"\")", "once": "(({}.split_once(\"a\") ?? (\"\", \"\")).1)", "ronce": "(({}.rsplit_once(\"a\") ?? (\"\", \"\")).0)",
    "words": "({}.split_whitespace().collect().first() ?? \"\")", "lines": "({}.lines().collect().last() ?? \"\")", "prefix": "({}.strip_prefix(\" \") ?? \"\")",
    "suffix": "({}.strip_suffix(\"t\") ?? \"\")", "name": "path.file_name({})", "parent": "path.parent({})", "stem": "path.stem({})", "ext": "path.extension({})",
    "bytes": "str.from_utf8_lossy({}.bytes())", "part_of_bytes": "str.from_utf8_lossy({}.bytes()[1..])",
}
RUN = {  # [int] -> [int]
    "from": "{}[1..]", "to": "{}[..5]", "left": "{}.split_at(6).0", "right": "{}.split_at(1).1", "chunk": "({}.chunks(5).collect()[0])",
    "window": "({}.windows(4).collect()[0])", "rest": "{}.remainder(3)", "tensor": "Tensor<int, [_]>.from({}, [{}.len()]).flatten()",
}
TENSOR = {  # Tensor<int, [_, _]> -> the same
    "reshape": "{}.reshape([2, _])", "reshape_rest": "{}.reshape([_, 4])", "own_shape": "{}.reshape({}.shape)", "rows": "{}[0..2]", "transpose": "{}.permute([1, 0])",
}
KINDS = {
    "str": (TEXT, "str", "String", 'fn make_str(n: int) -> String { mut s = String(); for i in 0..n { s += f" al{i}pha/be ta{i}.xa/ga\\nmma.t{i}xt" }; s }'),
    "run": (RUN, "[int]", "List<int>", "fn make_run(n: int) -> List<int> { mut l = List<int>(); for i in 0..n * 8 { l.push(i * 7) }; l }"),
    "tensor": (TENSOR, "Tensor<int, [_, _]>", "Tensor<int, [_, _]>",
               "fn make_tensor(n: int) -> Tensor<int, [_, _]> { mut l = List<int>(); for i in 0..24 { l.push(i * n) }; Tensor<int, [_, _]>.from(l, [6, 4]) }"),
}
WRAP = {
    "self": ("{t}", "{v}", "{r}"), "struct": ("Keep_{k}", "Keep_{k}({v}, 1)", "{r}.v"), "list": ("List<{t}>", "[{v}, {v}]", "{r}[1]"),
    "option": ("({t})?", "Some({v})", "({r}!)"), "tuple": ("({t}, int)", "({v}, 2)", "{r}.0"),
}
OWNER = {
    "local": "let s = make_{k}(3); let v = {e}; {w}", "changed": "mut s = make_{k}(2); s = make_{k}(3); let v = {e}; {w}",
    "branch": "let s = make_{k}(3); let z = make_{k}(4); let v = if s.len() > 100000 {{ let s = z; {e} }} else {{ {e} }}; {w}", "through": "let s = make_{k}(3); inner_{i}(s)",
    "later": "mut s = make_{k}(3); let v = {e}; {c}; {w}",
}
# What happens to the owner after the view was taken: the view keeps its value
CHANGE = {"str": "s.clear(); for _ in 0..40 {{ s += \"#?\" }}", "run": "for x in mut s {{ x = -5 }}; s.push(1)", "tensor": "s[0, 0] = -5; s[1] = Tensor<int, [_]>.full([4], -6)"}

def cases():
    for k, (ops, *_r) in KINDS.items():
        chains = [(a,) for a in ops] + list(itertools.product(ops, ops))
        for n, chain in enumerate(chains):
            once = len(chain) == 1
            for w, o in itertools.product(WRAP, OWNER):
                # Every pair in one form that changes from pair to pair, single functions in all of them
                if not once and (list(WRAP).index(w) + 5 * list(OWNER).index(o)) != n % 25: continue
                yield k, chain, w, o

def text(some):
    out = ["// Views of a local that a function gives back (tests/flow/views.py)"]
    kinds = {c[0] for c in some}
    for k in sorted(kinds):
        _, t, own, make = KINDS[k]
        out += [make, f"struct Keep_{k} {{ v: {t}, n: int }}"]
    main = ["fn main() {"]
    for i, (k, chain, w, o) in enumerate(some):
        ops, t, own, _ = KINDS[k]
        e = "s"
        for a in chain: e = ops[a].replace("{}", e)
        rt, rv, rr = (x.replace("{t}", t).replace("{k}", k) for x in WRAP[w])
        rv = rv.replace("{v}", "v")
        if o == "through": out.append(f"fn inner_{i}(s: {t}) -> {rt} {{ let v = {e}; {rv} }}")
        body = OWNER[o].replace("{c}", CHANGE[k]).format(k=k, e=e, w=rv, i=i)
        out.append(f"fn get_{i}() -> {rt} {{ {body} }}      // {k} {'.'.join(chain)} {w} {o}")
        main.append(f"    let r{i} = get_{i}(); let n{i} = make_{k}(5); let m{i} = make_{k}(3)")
        main.append(f"    let s{i} = make_{k}(3); let e{i} = {e.replace('s.', f's{i}.').replace('s[', f's{i}[') if False else twice(ops, chain, f's{i}')}")
        got = rr.replace("{r}", f"r{i}")
        main.append(f"    print({i}, f\"{{{got}:?}}\" == f\"{{e{i}:?}}\", n{i}.len() + m{i}.len() > 0)")
    return "\n".join(out + main + ["}"]) + "\n"

def twice(ops, chain, s):
    for a in chain: s = ops[a].replace("{}", s)
    return s

def run(path, opts):
    env = dict(os.environ, NO_COLOR="1"); env.setdefault("RUSH_MEMORY_MB", "1024")
    try: p = subprocess.run([RUSH, "run"] + opts + [path], stdin=subprocess.DEVNULL, capture_output=True, timeout=120, env=env)
    except subprocess.TimeoutExpired: return "time"
    if p.returncode == 0 and p.stdout.decode() == "".join(f"{i} true true\n" for i in range(run.n)): return ""
    lines = [l for l in p.stderr.decode(errors="replace").split("\n") if l.startswith(("error", "fatal"))]
    wrong = [l for l in p.stdout.decode(errors="replace").split("\n") if "false" in l]
    return (lines or wrong or [f"status {p.returncode}"])[0][:170]

modes = [["--interp", "--copies"], ["--interp"]] + ([] if "-n" in sys.argv else [["--copies"], []])
every = [c for i, c in enumerate(cases()) if i % N == P]
bad, refused, done, empty = 0, 0, 0, 0
def check(some):
    global bad, refused, done, empty
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "views.rush"); open(path, "w").write(text(some)); run.n = len(some)
        for m in modes:
            r = run(path, m)
            if not r: continue
            if len(some) > 1:
                h = len(some) // 2
                check(some[:h]); check(some[h:])
                return
            k, chain, w, o = some[0]
            if re.search(r"slice bound|index \d+ is outside|out of range|E0604", r): empty += 1; return      # the two do not go together
            front = r.startswith("error[E0") and not r.startswith(("error[E04", "error[E09"))
            print("not accepted" if front else "WRONG", k, ".".join(chain), w, o, " ".join(m), "|", r, flush=True)
            if front: refused += 1
            else: bad += 1
            if "-k" in sys.argv: open(f"build/view_{k}_{'_'.join(chain)}_{w}_{o}.rush", "w").write(text(some))
            return
    done += len(some)
for i in range(0, len(every), 16): check(every[i:i + 16])
print(f"views: {done} right, {bad} wrong, {refused} not accepted by the front end, {empty} pairs that slice more than there is")
sys.exit(1 if bad else 0)
