"""proved.py [all | PART | FILE...]   every program that exists runs with all checks, also those that are proved: one that fails was proved wrongly

Programs: tests of the language, the core, the lowering, the clauses, the proofs' own, examples, models, benchmarks. Without an argument one part of
twenty (another one with every commit), so that tests/run.sh stays quick; `all` takes minutes. A program that needs arguments, input or a network ends
in its own way: only the words "proved, but failed" count, and a compiler that ends with 70 or by a signal under -P but not without it."""
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tests", "prove", "fuzz"))
import limit  # noqa: E402

RUSH = os.environ.get("RUSH", os.path.join(ROOT, "build", "rush"))
PLACES = ["tests/lang", "tests/core", "tests/lower/run", "tests/clauses", "tests/prove/ok", "tests/prove/bad", "tests/programs", "tests/models", "tests/std", "bench", "examples"]
MORE = [x for x in os.environ.get("PROVED_ALSO", "").split(":") if x]


def programs():
    out = []
    for p in PLACES + MORE:
        for d, _, fs in os.walk(os.path.join(ROOT, p)):
            out += [os.path.join(d, f) for f in fs if f.endswith(".rush")]
    return sorted(out)


def judge(f):
    text = open(f, errors="replace").read()
    test = "\ntest \"" in "\n" + text and "fn main(" not in text
    cmd = ["nice", "-n", "15", RUSH] + (["test"] if test else []) + ["--paranoid", f]
    st, out, err = limit.run(cmd, 60, cwd=ROOT)
    if "proved, but failed" in out + err:
        said = [l for l in (out + err).split("\n") if l.strip()]
        k = next(i for i, l in enumerate(said) if "proved, but failed" in l)
        return f, "PROVED, BUT FAILED: " + " | ".join(said[k:k + 2])[:300]
    if st in ("time", "memory"): return f, None if st == "memory" else "time"
    if isinstance(st, int) and (st == 70 or st < 0):
        st2, _, _ = limit.run([c for c in cmd if c != "--paranoid"], 60, cwd=ROOT)
        if st2 != st: return f, "ends with %s under --paranoid, with %s without" % (st, st2)
        return f, "own"
    return f, "ran"


def main():
    fs = programs()
    part = sys.argv[1] if len(sys.argv) > 1 else None
    if part and not part.isdigit() and part != "all": fs = [os.path.abspath(x) for x in sys.argv[1:]]
    elif part != "all":
        if part is None:
            n = subprocess.run(["git", "rev-list", "--count", "HEAD"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
            part = int(n or 0) % 20
        fs = [x for i, x in enumerate(fs) if i % 20 == int(part)]
    ran = bad = slow = own = 0
    with ThreadPoolExecutor(1 if part == "all" else 2) as ex:
        for f, r in ex.map(judge, fs):
            if r == "ran": ran += 1
            elif r == "time" or r is None: slow += 1
            elif r == "own": own += 1
            else:
                bad += 1
                print("FAILED", os.path.relpath(f, ROOT), r, flush=True)
    print("proved: %d passed, %d failed, %d ended by a limit, %d the compiler cannot do yet" % (ran, bad, slow, own))
    return 1 if bad else 0


if __name__ == "__main__": sys.exit(main())
