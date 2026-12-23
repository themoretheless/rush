#!/usr/bin/env python3
"""cells.py PROGRAM   cells, drafts and tests on the real compiler: values with their types, repairs, variables of a session, rights, traps."""
import os
import base64
import sys

from world import World, write


def main():
    w = World(sys.argv[1], "cells")
    try:
        s = w.start(real=True, limit=60, args=["--debug"])

        def gives(code, value, ty=None, **more):
            r = s.run(code, **more)
            w.ok(code[:50], r["status"] == "ok" and r.get("value") == value and (ty is None or r["type"] == ty), r)
            return r

        gives("1 + 2", 3, "int")
        gives('mut m = Map<str, int>()\nfor w in "a b a".split(" ") { m.entry(w, 0) += 1 }\nprint(m)\nm["a"]', 2, "int")
        w.ok("printed", "printed:" in s.text and '{"a": 2, "b": 1}' in s.text, s.text)
        gives('"zwei"', "zwei", "str")
        gives("let p = (1.5, true)\np", "(1.5, true)")
        gives("geo.area(4)", 16, "int")
        gives('fs.read_text("data.txt")?', "hello\n")
        gives("mut s = 0\nfor x in [1.5, 2.5] { s += x }\ns", 4.0, "f64")
        r = gives('let xs = vec![1, 2]\nxs.len()', 2)
        w.ok("repairs are told", r["fixed"], r)
        # A repair by number
        r = s.run('let s = "abc"\ns.to_upercase()')
        w.ok("a mistake", r["status"] == "rejected" and r["diags"][0]["code"] == "E0206" and r["diags"][0]["at"] == "cell:2:3" and r["diags"][0]["fix"][0]["line"] == "s.to_uppercase()", r)
        r = s.tool("run", {"cell": r["cell"], "fix": ["F1"]})
        w.ok("its repair", r["status"] == "ok" and r["value"] == "ABC", r)
        # Places of a failure are those of the author
        r = s.run("let xs = [1, 2, 3]\nlet i = \"a b c d e\".split(\" \").count()\nxs[i]")
        w.ok("a trap", r["status"] == "trap" and r["trap"]["kind"] == "index" and r["trap"]["at"].startswith("cell:3:1"), r)

        # ---- variables stay
        a = s.run('struct P { x: int, name: str }\nlet p = P(x: 3, name: "a")\nmut xs = [1, 2, 3]\nmut m = Map<str, List<int>>()\nm["k"] = [5]\nlet (a, b) = (1, "zwei")')
        sid = a["session"]
        one = s.run("let n = 41\nlet half = 0.5\nlet wide = 1 << 4\nlet small = -3")["session"]
        gives("(n, half, wide, small)", "(41, 0.5, 16, -3)", session=one)
        gives("n + wide", 57, "int", session=one)
        gives("p.x + xs.len()", 6, session=sid)
        gives('m["z"] = [p.x, xs.len()]\nm', {"k": [5], "z": [3, 3]}, "Map<str, List<int>>", session=sid)
        gives("b.len() + a", 5, session=sid)
        r = s.run("xs[99]", session=sid)
        w.ok("a failure changes nothing", r["status"] == "trap", r)
        r = s.run('m["z"][0] = 100\nassert m.len() == 9', session=sid)
        gives('m["z"][0]', 3, session=sid)
        gives('let p = "other"\np', "other", "str", session=sid)
        gives("p", "other", "str", session=sid)
        gives("fn twice(n: int) -> int { n * 2 }\ntwice(4)", 8, session=sid)
        gives("fn twice(n: int) -> int { n * 3 }\ntwice(4)", 12, session=sid)
        gives("twice(5)", 15, session=sid)
        r = s.run("let q = P(x: 1)", session=sid)
        w.ok("types of earlier cells", r["status"] == "rejected" and "name" in r["diags"][0]["msg"], r)
        gives("let f = |x: int| x + a\nf(2)", 3, session=sid)
        r = s.run("f(1)", session=sid)
        w.ok("a closure does not stay", r["status"] == "rejected" and r["diags"][0]["code"] == "E0201", r)
        r = gives("mut big = List<int>()\nfor i in 0..300000 { big.push(i) }\nbig.len()", 300000, session=sid)
        for i in range(3):
            r = gives("big.push(1)\nbig.len()", 300001 + i, session=sid)
        r = s.run("p.len()", session=sid)
        w.ok("the session goes on", r["value"] == 5, r)

        # ---- the second page of the card comes when it is needed, once
        r = s.run("let m = sdf.nothing(3)")
        w.ok("the section about 3D", r["status"] == "rejected" and r["card"].startswith("## 3D") and "## " not in r["card"][3:], r)
        w.ok("only once", "card" not in s.run("let m = sdf.nothing(3)"))

        # ---- a type in another form: values of the old one are not read as the new one
        k = s.run("struct P { x: int }\nstruct Q { p: P }\nlet one = P(7)\nlet ps = [P(1)]\nlet two = Q(P(2))\nlet other = 5")["session"]
        s.run("struct P { x: int }\nlet more = P(8)", session=k)
        gives("one.x + more.x + other", 20, session=k)
        r = s.run("struct P { x: str, y: int }\nlet fresh = P(\"a\", 1)", session=k)
        w.ok("it is said", r["status"] == "ok" and "declared again" in r["note"], r)
        for name in ("one", "ps", "two", "more"):
            r = s.run(name, session=k)
            w.ok(f"{name} is gone", r["status"] == "rejected" and r["diags"][0]["code"] == "E0201", r)
        gives("other + fresh.y", 6, session=k)
        r = s.run("let chain = [1, 2].map(|a| a + 1)\nlet n = 3")
        gives("n", 3, session=r["session"])

        # ---- no GPU in the lock, and nobody stumbles over it
        gives("(gpu.is_available(), gpu.devices().len())", "(false, 0)")
        gives("mut out = [f32(0.0); 1000]\npar(gpu) for i in 0..1000 { out[i] = f32(i) * 2.0 }\nout[17]", 34.0)

        # ---- tests with inputs, a race
        r = s.run('test "p" for xs: [int], n: int requires n > 0 { assert xs.len() < 3 || n > 5 }')
        w.ok("a counterexample as code", r["status"] == "failed" and "fails for ([" in r["tests"]["fails"][0] and "-->" not in r["tests"]["fails"][0], r)
        r = s.run("fn slow(n: int) -> int { mut t = 0; for i in 0..n { t += i % 7 }; t }\nfn two(n: int) -> int { slow(n) + 1 }\nlet r = dev.race(|n: int| slow(n), |n: int| slow(n) + slow(2 * n), 1000)\n(r.equal, r.factor > 2.0, r.factor < 4.5)")
        w.ok("a race", r["status"] == "ok" and r["value"] == "(false, true, true)", r)

        # ---- whole programs, tests, mistakes that are not the author's
        r = s.run('fn main() { print("hi") }')
        w.ok("main runs", r["status"] == "ok" and r["out"] == "hi\n", r)
        gives("fn main() -> int { 6 * 7 }", 42)
        r = s.run('fn main() -> () ! Error { print(fs.read_text("nothing.txt")?) }')
        w.ok("main with an error", r["status"] == "trap" and "nothing.txt" in r["out"], r)
        r = s.run('fn main() { print("hi") }\n1 + 1')
        w.ok("main beside statements", r["value"] == 2 and "was not called" in r["note"] and "out" not in r, r)
        r = s.run('fn sq(n: int) -> int { n * n }\ntest "good" { assert sq(3) == 9 }\ntest "wrong" { assert sq(3) == 8 }')
        w.ok("the first word says so", r["status"] == "failed", r)
        w.ok("tests of a cell run", r["tests"]["passed"] == 1 and r["tests"]["failed"] == 1 and "wrong" in str(r["tests"]["fails"]), r)
        r = s.tool("test", {"only": "good"})
        w.ok("the tool test knows them", r["passed"] == 1 and r["status"] == "pass", r)
        r = s.run("fn f() -> f64 { 3.0 * MM }\nf()")
        w.ok("names that are known everywhere", r["status"] == "ok" and r["value"] == 0.003, r)
        r = s.run("fn g() -> int ! Error { let x = 3\n    Ok(x) }\nlet xs = [1, 2]\nlet ys = xs.to_list()\nys")
        w.ok("repairs in words", r["status"] == "ok" and not [x for x in r.get("fixed", []) if "``" in x], r)

        # ---- the library is compiled ahead: the same answers, sooner
        w.ok("the library is ready", s.heard("the library is ready", 40), s.err[-500:])
        for i in range(3):
            r = gives('fs.read_text("data.txt")?', "hello\n")
            gives('mut m = Map<str, int>()\nfor w in "a b a".split(" ") { m.entry(w, 0) += 1 }\nm', {"a": 2, "b": 1})
            gives('json.parse("{\\"a\\": [1, 2.5]}")?["a"][1].as_f64()', "Some(2.5)")
            gives('let xs = [3, 1, 2].sorted()\nf"{xs} {1.5:.2} {xs.len():>3}"', "[1, 2, 3] 1.50   3")
        w.ok("sooner", r["cost"]["compile_us"] < 400000, r["cost"])
        r = s.run('let t = "x".repeat(3)\nt[9..]')
        w.ok("a failure in code that was ready", r["status"] in ("trap", "rejected"), r)

        # ---- the toolchain and other servers as modules
        r = s.run('let r = json.parse(dev.check(code: "fn f() -> int { true }")?)?\nr["errors"].as_int()')
        w.ok("dev.check", r["status"] == "ok" and "1" in str(r["value"]), r)
        r = s.run('json.parse(dev.search("read_text", limit: 2)?)?["hits"].len()')
        w.ok("dev.search", r["status"] == "ok" and r["value"] in (1, 2), r)
        r = s.run("dev.mcp.servers()?")
        w.ok("dev.mcp.servers", r["status"] == "ok", r)
        r = s.run("dev.jobs()?")
        w.ok("dev.jobs", r["status"] == "ok", r)

        # ---- rights are asked for before code is made
        r = s.run('fs.write_text("out/x.txt", "a")?')
        w.ok("no is no", r["status"] == "denied" and r["needs"] == ["fs.write:out/x.txt"] and not os.path.exists(f"{w.proj}/out/x.txt") and len(s.asked) == 1, r)
        s.grant = "once"
        r = s.run('fs.write_text("out/x.txt", "a")?')
        w.ok("yes", r["status"] == "ok" and open(f"{w.proj}/out/x.txt").read() == "a" and any("out/x.txt" in x for x in r["did"]), r)
        s.grant = "no"
        r = s.run('let n = "secret"\nfs.read_text(f"../outside/{n}.txt")')
        w.ok("a computed name", "the-secret" not in str(r), r)

        for more in ("", "print(3)\n"):
            r = s.run('fn main() ! Error { print(1) }\ntest "x" { assert [2, 1].sorted() == [1, 2] }\n' + more)
            w.ok("tests beside a main", r["status"] == "ok" and r["tests"] == {"passed": 1, "failed": 0} and r["out"] == ("3\n" if more else "1\n"), r)

        # ---- a picture as the value
        for code, size in (("mut img = Image<Rgba8>.new(40, 30, Rgba8(255, 0, 0))\nimg[3, 4] = Rgba8(0, 0, 255)\nimg", (40, 30)), ("Image<Rgba8>.new(3200, 800, Rgba8(1, 2, 3))", (1600, 400)), ("Image<Color>.new(5, 6, Color(1, 0, 0))", (5, 6))):
            rid = s.begin("tools/call", {"name": "run", "arguments": {"code": code, "wait_ms": 60000}})
            a = s.end(rid)["result"]
            pics = [c for c in a["content"] if c["type"] == "image"]
            data = base64.b64decode(pics[0]["data"]) if pics else b""
            w.ok(f"a picture of {size}", len(pics) == 1 and data[:4] == b"\x89PNG" and (int.from_bytes(data[16:20], "big"), int.from_bytes(data[20:24], "big")) == size and a["structuredContent"]["value"].startswith(f"{size[0]} x {size[1]}"), str(a)[:600])

        # ---- tests of a cell that was rejected do not exist; a proof knows what the session has declared
        s.run('fn half(n: int) -> int { n / 2 }\ntest "half" { assert half(4) == 2 }')
        r = s.tool("test", {"only": "half"})
        w.ok("tests of the session", r["status"] == "pass" and r["passed"] == 1, r)
        s.run('fn third(n: int) -> int { nn / 3 }\ntest "third" { assert third(4) == 2 }')
        r = s.tool("test", {})
        w.ok("tests of a rejected cell", r["status"] == "rejected" and "was rejected" in r["note"], r)
        s.run("prove fn larger(a: int, b: int) -> int\n    ensures result >= a && result >= b\n{ if a > b { a } else { b } }")
        r = s.tool("prove", {"target": "larger"})
        w.ok("a proof of a function of the session", r.get("verdict") == "proved", r)

        # What was rejected because it is not proved yet is what `prove` is asked about
        s.run("prove fn most(xs: [int]) -> int\n    requires xs.len() > 0\n    ensures exists i in 0..xs.len(): xs[i] == result\n{ mut best = xs[0]; for x in xs { if x > best { best = x } }; best }")
        r = s.tool("prove", {"target": "most", "mode": "goal"})
        w.ok("a proof of a rejected cell", r.get("verdict") == "open" and r["goals"], r)
        r = s.run('fs.write_text("/private/tmp/nothing-of-ours.txt", "x")?', allow=[])
        w.ok("a refused file says how a value comes back", r["status"] == "denied" and r["note"].startswith("A picture or a text needs no file"), r)

        # ---- search
        def names(q, **more):
            return [h["name"] for h in s.tool("search", dict(more, query=q))["hits"]]

        r = s.tool("search", {"query": "prove fn | invariant | forall"})["hits"]
        w.ok("words of the language", len(r) >= 3 and r[0]["kind"] == "doc" and "```rush" in r[0]["doc"], r)
        r = [h for h in s.tool("search", {"query": "sigmoid"})["hits"] if "Float" in h["name"]]
        w.ok("each function has its own line", r and all("gelu" not in h.get("doc", "") for h in r), r)
        r = s.tool("check", {"code": "let x = [1, 2].map(?f).collect()\nprint(x[0] + 1)", "tries": ["|a| a + 1", '|a| "x"']})
        w.ok("tries fill the only hole", [t["ok"] for t in r["tries"]] == [True, False], r)
        for q, name in (("ring", "sdf.torus"), ("argv", "env.args"), ("subcommand", "cli.parse"), ("Soa", "Soa")):
            r = s.tool("search", {"query": q, "detail": "doc"})["hits"]
            w.ok(f"search {q}", any(h["name"].endswith(name) for h in r) and (q != "Soa" or any("columns" in h.get("doc", "") for h in r)), r)
        rid = s.begin("tools/call", {"name": "search", "arguments": {"query": "Rng.f64", "detail": "body"}})
        a = s.end(rid)["result"]
        w.ok("the source of a function of the library", any("fn f64(mut self)" in c["resource"]["text"] for c in a["content"] if c["type"] == "resource"), str(a)[:700])
        r = names("random integer")
        w.ok("all words first", len(r) < 8 and "Rng" in r[0], r)
        r = names("Mul")
        w.ok("no noise behind a name", len(r) <= 4 and "Add" in r[0], r)

        s.run("1")
        # ---- drafts, the project, tests
        r = s.tool("check", {"code": "fn f(a: int) -> str { a }"})
        w.ok("a draft with a wrong type", r["ok"] is False and r["diags"][0]["code"] == "E0308" and r["diags"][0]["at"] == "code:1:23", r)
        w.ok("the project", s.tool("check", {})["ok"])
        write(f"{w.proj}/geo.rush", 'pub fn area(s: int) -> int { s * s }\n\ntest "area" { assert area(3) == 9 }\ntest "bad" { assert area(2) == area(3) }\ntest "late" { let xs = [1]; assert xs[area(1)] == 1 }\n')
        r = s.tool("test", {})
        w.ok("tests", r["status"] == "fail" and (r["passed"], r["failed"]) == (1, 2) and [f["name"] for f in r["fails"]] == ["geo.test bad", "geo.test late"], r)
        r = s.tool("test", {"only": "geo.test area"})
        w.ok("one test", r["status"] == "pass" and r["passed"] == 1, r)
        write(f"{w.proj}/geo.rush", "pub fn area(s: int) -> str { s * s }\n")
        r = s.tool("check", {})
        w.ok("a mistake in the project", r["ok"] is False and r["diags"][0]["at"].startswith("geo.rush:1:"), r)
        gives("6 * 7", 42)
        w.ok("the end", s.close()[0] == 0)
    finally:
        bad = w.end()
    return bad


if __name__ == "__main__":
    sys.exit(main())
