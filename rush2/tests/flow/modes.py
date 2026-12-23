#!/usr/bin/env python3
"""The same programs as machine code with copies everywhere and with the answers of the memory analysis: same status, output and messages?

  python3 tests/flow/modes.py [-j N] [-t SECONDS] [-o FILE] FILE_OR_FOLDER ...      env RUSH = the compiler (build/rush)

What a program prints is not compared with an expected text here, only the two modes with each other. A program that differs runs once more,
so that times, addresses and the order of tasks do not count: `unsteady` when a mode does not agree with itself.
REFUSED: E0401 or E0402 in a program whose text does not mention it."""
import concurrent.futures, os, re, subprocess, sys, tempfile

RUSH = os.path.abspath(os.environ.get("RUSH", "build/rush"))
args, jobs, limit, out = [], 2, 60, None
it = iter(sys.argv[1:])
for a in it:
    if a == "-j": jobs = int(next(it))
    elif a == "-t": limit = int(next(it))
    elif a == "-o": out = open(next(it), "w")
    else: args.append(a)

def programs():
    for a in args:
        if os.path.isfile(a): yield a; continue
        for at, _, names in sorted(os.walk(a)):
            for n in sorted(names):
                if n.endswith(".rush"): yield os.path.join(at, n)

def allowed(path):
    r = []
    for l in open(path, encoding="utf-8", errors="replace"):
        m = re.match(r"//! allow: (.*)", l)
        if m: r += ["--allow", m.group(1).strip()]
    return r

def run(path, mode):
    env = dict(os.environ, NO_COLOR="1", TERM="dumb", LC_ALL="C.UTF-8")
    env.setdefault("RUSH_MEMORY_MB", "1024")
    text = open(path, encoding="utf-8", errors="replace").read()
    cmd = "test" if "//! mode: test" in text else "run"
    with tempfile.TemporaryDirectory() as d:
        env["TMPDIR"] = d
        try:
            p = subprocess.run([RUSH, cmd, mode] + allowed(path) + [os.path.abspath(path)], cwd=d, env=env, stdin=subprocess.DEVNULL,
                               capture_output=True, timeout=limit)
        except subprocess.TimeoutExpired: return ("time", b"", b"")
    clean = lambda b: re.sub(rb"0x[0-9a-f]+", b"ADDR", re.sub(rb"\d+(\.\d+)? ?(ns|us|ms|s)\b", b"TIME", b.replace(d.encode(), b"DIR")))
    return (p.returncode, clean(p.stdout), clean(p.stderr))

def both(path):
    a, b = run(path, "--copies"), run(path, "-m")
    if a == b:
        m = re.search(rb"error\[(E040[12])\][^\n]*\n[^\n]*", a[2])
        if m and not re.search(r"^// ?!? ?.*E040", open(path, encoding="utf-8", errors="replace").read(), re.M): return path, "REFUSED", m.group(0).decode()
        return path, "refused" if b"error[" in a[2] else "same", ""
    a2, b2 = run(path, "--copies"), run(path, "-m")
    if a2 == b2 or a != a2 or b != b2: return path, "unsteady", ""
    what = f"status {a[0]} / {b[0]}"
    for i, name in ((1, "output"), (2, "messages")):
        x, y = a[i].split(b"\n"), b[i].split(b"\n")
        for k in range(max(len(x), len(y))):
            u, v = x[k] if k < len(x) else b"<end>", y[k] if k < len(y) else b"<end>"
            if u != v: what += f"\n    {name} line {k + 1}: {u[:110]!r}\n      with -m: {v[:110]!r}"; break
    kind = "out of memory or time with copies only" if a[0] == "time" or b"memory" in a[2] and b"memory" not in b[2] else "DIFFER"
    return path, kind, what

count = {}
def say(s):
    print(s, flush=True)
    if out: print(s, file=out, flush=True)
with concurrent.futures.ThreadPoolExecutor(jobs) as ex:
    for path, kind, what in ex.map(both, programs()):
        count[kind] = count.get(kind, 0) + 1
        if kind not in ("same", "refused"): say(f"{kind} {path} {what}")
say("modes: " + ", ".join(f"{n} {k}" for k, n in sorted(count.items())))
sys.exit(1 if count.get("DIFFER") or count.get("REFUSED") else 0)
