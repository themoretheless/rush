#!/usr/bin/env python3
"""work.py PROGRAM   changes of a project and proofs on the real compiler: an edit adds no mistakes, repairs by number, tests that depend on it,
goals and lines that are tried."""
import os
import sys

from world import World, write


def main():
    w = World(sys.argv[1], "work")
    try:
        write(f"{w.proj}/use.rush", 'pub fn both(a: int, b: int) -> int { geo.area(a) + geo.area(b) }\n\ntest "both" { assert both(3, 4) == 25 }\n')
        s = w.start(real=True, limit=90)
        s.grant = "for this session"

        def text(p):
            return open(f"{w.proj}/{p}").read()

        def edit(*edits, **more):
            return s.tool("edit", dict(more, edits=[dict(zip(("op", "target", "text", "old"), e)) for e in edits]))

        r = edit(("insert", "geo.rush", 'pub fn cube(s: int) -> int { s * area(s) }\n\ntest "cube" { assert cube(3) == 27 }'))
        w.ok("an edit", r["status"] == "applied" and "cube" in text("geo.rush") and r["tests"] == {"passed": 2, "failed": 0}, r)
        r = edit(("insert", "bank.rush", "pub fn one() -> int { 1 }"))
        w.ok("insert makes the file", r["status"] == "applied" and "one" in text("bank.rush"), r)
        r = s.tool("edit", {"edits": {"op": "insert", "target": "bank", "text": "pub fn two() -> int { one() + 1 }"}})
        w.ok("one edit without a list, a file without its ending", r.get("status") == "applied" and "two" in text("bank.rush"), r)
        r = s.tool("edit", {"edits": '[{"op": "within", "target": "bank.rush", "old": "one() + 1", "text": "1 + one()"}]'})
        w.ok("the list as a text, a file as the place", r.get("status") == "applied" and "1 + one()" in text("bank.rush"), r)
        r = edit(("replace", "geo.cube", "pub fn cube(s: int) -> int { s * s }"))
        w.ok("a test that fails now", r["status"] == "applied" and r["tests"]["failed"] == 1 and "cube" in str(r["tests"]["fails"]), r)
        r = edit(("replace", "geo.cube", "pub fn cube(s: int) -> int { s * area(s) }"), test="all")
        w.ok("all tests", r["tests"] == {"passed": 3, "failed": 0}, r)
        # ---- what became more expensive, and the thin functions
        edit(("create", "cost.rush", "pub fn sum(xs: [int]) -> int { mut s = 0; for x in xs { s +%= x }; s }\npub fn same(n: int) -> int { n }"))
        r = edit(("replace", "cost.sum", "pub fn sum(xs: [int]) -> int { mut ys = List<int>(); for x in xs { ys.push(x *% 2) }; mut s = 0; for y in ys { s +%= y }; s }"))
        w.ok("an edit says what costs more", any("cost.sum" in c and "memory 0 -> " in c for c in r.get("costs", [])) and not any("same" in c for c in r["costs"]), r)
        rev = r["rev"]

        def text_of(code, **more):
            r = s.run(f"print({code}?)", wait_ms=90000, **more)
            return r.get("out") or str(r)

        t = text_of('dev.outline("cost")')
        w.ok("outline", "cost.sum: " in t and "cost.same: " in t and "geo" not in t, t)
        t = text_of('dev.allocs("cost.sum")')
        w.ok("allocs", "memory in a loop at" in t and "loop at `" not in t.split("memory")[0], t)
        r = s.run('dev.rename("cost.same", "equal")?', allow=["edit"])
        w.ok("rename", r["status"] == "ok" and "fn equal" in text("cost.rush"), r)
        t = text_of(f'dev.diff("{rev}")')
        w.ok("diff", "+pub fn equal" in t and "-pub fn same" in t, t)
        w.ok("refs", "cost.rush" in text_of('dev.refs("equal")'), "")
        w.ok("docs", "requires" in text_of('dev.docs("ensures")'), "")
        s.run("nothing_here(1)")
        t = text_of("dev.recap()")
        w.ok("recap", "last cell was rejected: E0201" in t and "last question to the user" in t, t)
        edit(("delete", "cost.rush"))
        # ---- repairs of an edit are tried; all tests that fail have a name
        r = s.tool("edit", {"edits": [{"op": "create", "target": "bad.rush", "text": "pub fn size(xs: [int]) -> int { xs.lenn() }\npub fn half(n: int) -> f64 { n / 2 + twise(n) }\n"}]})
        fixes = [f for d in r["diags"] for f in d.get("fix", [])]
        w.ok("each repair says what follows", r["status"] == "refused" and fixes and all(f.get("then") for f in fixes) and not any(f["then"][0] in "!0123456789" for f in fixes), r)
        r = edit(("create", "two.rush", 'test "one" { assert 1 + 1 == 3 }\ntest "two" { assert "a".len() == 2 }\ntest "three" { assert true }'))
        w.ok("both failures have a name", r["tests"]["failed"] == 2 and len(r["tests"]["fails"]) == 2 and "one" in r["tests"]["fails"][0] and "two" in r["tests"]["fails"][1], r)
        edit(("delete", "two.rush"))
        # ---- what a function costs, and why
        write(f"{w.proj}/sums.rush", """pub fn total(xs: [f32]) -> f32 {
    mut s = f32(0)
    for x in xs { s += x * 2.0 }
    s
}
pub fn walk(xs: [int], key: int) -> int {
    for i in 0..xs.len() { if xs[i] == key { return i } }
    0
}
pub fn lists(n: int) -> int {
    mut sum = 0
    for i in 0..n { mut xs = List<int>(); xs.push(i); sum += xs.len() }
    sum
}
bench "total 1000" { total([f32(1.0); 1000]) }
""")

        def said(code, **more):
            return s.run(f"print({code}?)", wait_ms=90000, **more).get("out", "")

        t = said("dev.bench()")
        w.ok("a bench of the project", 'bench "total 1000": ' in t and " instructions, " in t and " cycles" in t and "last time" not in t, t)
        t = said("dev.bench()")
        w.ok("the change since the last time", "the last time: " in t and " %)" in t, t)
        k = s.run('fn fib(n: int) -> int { if n < 2 { n } else { fib(n - 1) + fib(n - 2) } }\nbench "fib" { fib(12) }')
        w.ok("a cell with a bench says how it is measured", "dev.bench" in k.get("note", ""), k)
        t = said('dev.bench("fib")', session=k["session"])
        w.ok("a bench of the session", t.startswith('bench "fib": ') and "total" not in t, t)
        t = said('dev.bench(code: "fib(5)")', session=k["session"])
        w.ok("only the work that was given", t.startswith('bench "code": ') and "total" not in t and '"fib"' not in t, t)
        t = said('dev.bench(code: "let xs = [1]; let i = xs.len(); xs[i]")')
        w.ok("a bench that fails", "has failed" in t and "index" in t, t)
        t = said('dev.bench(code: "nothing(1)")')
        w.ok("a bench with a mistake", "E0201" in t and "nothing" in t, t)
        t = said('dev.why("sums.total")')
        w.ok("a loop with vectors", "loop at `for x in xs { s += x * 2.0 }` (sums.rush:3): vectors, " in t and "the time of bench \"total 1000\":" in t and " % " in t, t)
        t = said('dev.why("sums.walk")')
        w.ok("a loop that is left early", "(sums.rush:7)" in t and "one round after the other" in t, t)
        t = said('dev.why("sums.lists")')
        w.ok("memory in a loop", "memory in a loop at `for i in 0..n { mut xs" in t and "clear()" in t, t)
        k = s.run("struct Read { sensor: int, ok: bool }\nlet xs = (0..4000).map(|i| Read(i % 64, i % 7 > 0)).collect()\nfn busiest(xs: [Read]) -> int {\n    mut best = 0\n    mut most = 0\n    for s in 0..64 {\n        mut n = 0\n        for x in xs { if x.sensor == s && x.ok { n += 1 } }\n        if n > most { most = n; best = s }\n    }\n    best\n}")
        t = said('dev.bench(code: "busiest(xs)")', session=k["session"])
        w.ok("the work names a value of the session", t.startswith('bench "code": ') and "instructions" in t, [t, k])
        t = said('dev.why(code: "busiest(xs)")', session=k["session"])
        w.ok("the same data again and again", "again for each `s` of `0..64`" in t and "indexed by `x.sensor`" in t, t)
        w.ok("the time goes there", "for x in xs" in t.split("loop at")[0] and "rush:" not in t, t)
        s.run('bench "busiest" { busiest([Read(1, true), Read(2, false), Read(1, true)]) }', session=k["session"])
        t = said('dev.why("busiest")', session=k["session"])
        w.ok("a function before a bench of this name", "again for each" in t, t)
        r = s.run('dev.why("nobody")?')
        w.ok("why of nothing", "nobody" in str(r) and r["status"] == "trap", r)
        before = text("geo.rush")
        r = edit(("replace", "geo.area", "/// The area of a square.\npub fn area(s: int) -> str { f\"{s * s}\" }"))
        w.ok("a change that breaks others", r["status"] == "refused" and any(d["at"].startswith("use.rush") for d in r["diags"]) and text("geo.rush") == before, r)
        r = edit(("replace", "geo.area", "/// The area of a square.\npub fn area(side: int, k: int = 1) -> int { side * side * k }"), test="none")
        w.ok("one that fits", r["status"] == "applied" and "tests" not in r, r)
        # Certain repairs are written, others by number
        r = edit(("insert", "geo.rush", "pub fn total(xs: [f64]) -> f64 {\n    mut s = 0\n    for x in xs { s += x }\n    s\n}"))
        w.ok("a certain repair is written", r["status"] == "applied" and "mut s = 0.0" in text("geo.rush"), [r, text("geo.rush")])
        r = edit(("insert", "geo.rush", 'pub fn loud(s: str) -> str { s.to_upercase() }'))
        w.ok("a mistake with a repair", r["status"] == "refused" and r["diags"][0]["fix"], r)
        r = s.tool("edit", {"cell": r["cell"], "fix": ["F1"]})
        w.ok("the repair by number", r["status"] == "applied" and "to_uppercase" in text("geo.rush"), r)
        # A project with mistakes can be edited, also when some stay
        write(f"{w.proj}/bad.rush", "fn a() -> int { \"x\" }\n\nfn b() -> int { \"y\" }\n")
        r = edit(("replace", "bad.a", "fn a() -> int { 1 }"))
        w.ok("one mistake less", r["status"] == "applied" and len(r["diags"]) == 1 and r["diags"][0]["at"].startswith("bad.rush:3"), r)
        r = edit(("replace", "bad.b", "fn b() -> int { 2 }"))
        w.ok("none left", r["status"] == "applied" and r["diags"] == [], r)
        r = edit(("insert", "bad.rush", 'test "end" { mut i = 0; while true { i = (i + 1) % 7 } }'), test="none")
        w.ok("dry", edit(("delete", "bad.rush", ""), dry=True, test="none")["status"] == "dry")

        # ---- proofs
        write(f"{w.proj}/bad.rush", "pub fn at(xs: [int], i: int) -> int { xs[i] }\n\npub fn safe(xs: [int], i: int) -> int requires 0 <= i && i < xs.len() { xs[i] }\n\n"
              "pub fn sum_to(n: int) -> int requires 0 <= n && n < 1000 ensures 0 <= result {\n    mut s = 0\n    mut i = 0\n    while i < n {\n        s += i\n        i += 1\n    }\n    s\n}\n")
        r = s.tool("prove", {"target": "bad.safe", "mode": "auto"})
        w.ok("proved", r["verdict"] == "proved" and r["goals"] == [], r)
        r = s.tool("prove", {"target": "bad.at", "mode": "auto"})
        w.ok("open", r["verdict"] == "open" and r["goals"][0]["id"] == "index xs[i]" and r["goals"][0]["at"] == "bad.rush:1:39", r)
        goal = r["goals"][0]["id"]
        r = s.tool("prove", {"target": "bad.at", "mode": "try", "goal": goal, "tries": ["assert 0 <= i && i < xs.len()", "assert i >= 0", "assert nonsense("]})
        w.ok("lines that are tried", [t["verdict"] for t in r["tries"]][1:] == ["open", "error"] and text("bad.rush").startswith("pub fn at(xs: [int], i: int) -> int { xs[i] }"), r)
        r = s.tool("prove", {"target": "bad.sum_to", "mode": "goal"})
        w.ok("a loop", r["verdict"] in ("open", "proved"), r)
        w.ok("no function", "error" in s.tool("prove", {"target": "bad.nothing", "mode": "auto"}))
        w.ok("the end", s.close()[0] == 0)
        # ---- a project whose files end with .r; without main.r such a file is not made
        s = w.start(real=True, limit=90)
        s.grant = "for this session"
        r = edit(("create", "side.r", "pub fn one() -> int { 1 }"))
        w.ok("no .r beside .rush", "main.r" in str(r) and not os.path.exists(f"{w.proj}/side.r"), r)
        w.ok("the end of the first", s.close()[0] == 0)
        for f in os.listdir(w.proj):
            if f.endswith(".rush"):
                os.remove(f"{w.proj}/{f}")
        write(f"{w.proj}/main.r", "fn main() { print(yard.area(3)) }\n")
        write(f"{w.proj}/yard.r", 'pub fn area(s: int) -> int { s * s }\n\ntest "area" { assert area(3) == 9 }\n')
        s = w.start(real=True, limit=90)
        s.grant = "for this session"
        r = edit(("replace", "yard.area", "pub fn area(s: int) -> int { s * s + 0 }"))
        w.ok("an edit of a .r file", r["status"] == "applied" and "+ 0" in text("yard.r") and r["tests"] == {"passed": 1, "failed": 0}, r)
        r = edit(("insert", "yard", "pub fn cube(s: int) -> int { s * area(s) }"))
        w.ok("a .r file without its ending", r["status"] == "applied" and "cube" in text("yard.r"), r)
        r = edit(("create", "gate.r", "pub fn wide() -> int { 2 }"))
        w.ok("a new .r file", r["status"] == "applied" and "wide" in text("gate.r"), r)
        t = text_of('dev.outline("yard")')
        w.ok("outline of a .r file", "yard.cube: " in t, t)
        t = text_of("yard.cube(3) + gate.wide()")
        w.ok("a cell uses .r files", "29" in t, t)
        w.ok("the end of the second", s.close()[0] == 0)
    finally:
        bad = w.end()
    return bad


if __name__ == "__main__":
    sys.exit(main())
