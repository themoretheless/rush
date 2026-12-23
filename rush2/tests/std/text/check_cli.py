#!/usr/bin/env python3
"""check_cli.py [COUNT] [SEED]   std/cli.rush: values are chosen first and written as arguments in all the ways that the rules of 9.3 allow,
in any order; reading must give them back. Then arguments thrown together: every answer is a value or an Err"""
import json
import sys

from common import arguments, compare, quote

HEAD = """
enum Pace { Slow, VeryFast }
struct Args { dir: str, count: int, files: List<str>, out_dir: str = "o", ratio: f64 = 1.5, pace: Pace = Pace.Slow, note: str?, tag: List<int> = [], quiet: bool = false, color: bool = true }
enum Tool { Copy(from: str, to: str, deep: bool), Status, Rate(value: f64, name: str = "") }
fn read(args: [str]) { print(match cli.parse_from<Args>(args) { Ok(x) => json.stringify(x), Err(_) => "Err" }) }
fn any(args: [str]) {
    match cli.parse_from<Args>(args) { Ok(_) => {}, Err(e) => assert !e.text.is_empty() }
    match cli.parse_from<Tool>(args) { Ok(_) => {}, Err(e) => assert !e.text.is_empty() }
    print("done")
}""".replace(', name: str = ""', "")
WORDS = ["a", "b c", "", "5", "true", "null", '"q"', "é", "x=y", "[1]", "a.txt"]


def main():
    n, rnd = arguments(100)
    cases = []
    for _ in range(n):
        v = {"dir": rnd.choice(WORDS), "count": rnd.randrange(-99, 99), "files": [rnd.choice(WORDS) for _ in range(rnd.randrange(3))]}
        groups = []

        def option(key, short, texts, value):
            name = "--" + key.replace("_", "-")
            for t in texts:
                k = rnd.randrange(4)
                groups.append([name, t] if k == 0 else [name + "=" + t] if k == 1 else ["-" + short, t] if k == 2 or t == "" or t[0] == "=" else ["-" + short + t])
            v[key] = value
        v.update(out_dir="o", ratio=1.5, pace="Slow")
        if rnd.random() < .5:
            w = rnd.choice(WORDS + ["-x", "--quiet", "--"])
            option("out_dir", "o", [w], w)
        if rnd.random() < .5:
            t = rnd.choice(["0.25", "-3", "1e3", "0"])
            option("ratio", "r", [t], float(t))
        if rnd.random() < .5:
            t = rnd.choice(["slow", "very-fast", "VeryFast"])
            option("pace", "p", [t], "Slow" if t == "slow" else "VeryFast")
        if rnd.random() < .5:
            w = rnd.choice(WORDS)
            option("note", "n", [w], w)
        tags = [rnd.randrange(-9, 9) for _ in range(rnd.choice([0, 0, 1, 2]))]
        v["tag"] = tags
        option("tag", "t", [str(t) for t in tags], tags)
        v["quiet"], v["color"] = rnd.random() < .5, rnd.random() < .5
        if v["quiet"]:
            groups.append([rnd.choice(["--quiet", "-q", "--quiet=true"])])
        if not v["color"]:
            groups.append([rnd.choice(["--no-color", "--color=false"])])
        # tags keep their order, the rest may stand anywhere between the positions
        plain = [[v["dir"]], [str(v["count"])]] + [[f] for f in v["files"]]
        tag_groups = groups[len(groups) - (v["quiet"] + (not v["color"])) - len(tags):][:len(tags)]
        others = [g for g in groups if g not in tag_groups]
        args = plain[:]
        for g in others:
            args.insert(rnd.randrange(len(args) + 1), g)
        at = 0
        for g in tag_groups:
            at = rnd.randrange(at, len(args) + 1)
            args.insert(at, g)
            at += 1
        want = json.dumps({k: v[k] for k in ("dir", "count", "files", "out_dir", "ratio", "pace", "note", "tag", "quiet", "color") if k in v}, ensure_ascii=False, separators=(",", ":"))
        cases.append(("read([%s])" % ", ".join(quote(a) for g in args for a in g), want))
    parts = WORDS + ["-", "--", "---", "-q", "-qc", "--out-dir", "--tag", "-t", "--help", "-h", "--no-quiet", "--color=", "=", "copy", "status", "rate", "1", "-1", "-é", "--é", "-t=", "--deep", "--ratio=x"]
    for _ in range(n):
        cases.append(("any([%s])" % ", ".join(quote(rnd.choice(parts)) for _ in range(rnd.randrange(1, 7))), "done"))
    return bool(compare("cli", HEAD, cases))


sys.exit(main())
