#!/usr/bin/env python3
"""check_regex.py [COUNT] [SEED]   std/regex.rush against Python's re (re.ASCII): random patterns on random texts, all matches with their groups; damaged
patterns only have to give a value or an Err. Python repeats a group that can be empty in its own way, so such groups are not repeated here"""
import json
import re
import sys

from common import arguments, quote, run

LETTERS = "abcAB1 _\né"
HEAD = """
fn all(p: str, t: str, fold: bool) {
    let r = match Regex.new(p, fold) { Ok(r) => r, Err(e) => { print(f"Err {e.text}"); return } }
    let ms = r.find_all(t)
    assert r.is_match(t) == !ms.is_empty(), p
    if let Some(m) = r.find(t) { assert m == ms[0], p }
    print(json.stringify(ms.map(|m| (m.text, m.start, m.groups)).collect()))
}
fn any(p: str) { print(match Regex.new(p) { Ok(r) => f"{r.find_all("ab1 (a)\\né").len() >= 0}", Err(_) => "true" }) }"""


def atom(rnd, d):
    k = rnd.randrange(14 if d < 3 else 8)
    if k < 4:
        return rnd.choice(["a", "b", "c", "é", "1", "A", "ab", "ba"]), False
    if k == 4:
        return rnd.choice([".", r"\d", r"\w", r"\s", r"\W", r"\S", r"\D", "[^a]", "[a-c]", "[ab1]", r"[\d_]", "[^\\w]", "[é-ü]", "[^é]", r"\n", "_"]), False
    if k == 5:
        return rnd.choice(["^", "$", r"\b", r"\B", r"\A", r"\z"]), True
    if k < 8:
        return rnd.choice("abc"), False
    t, empty = either(rnd, d + 1)
    return rnd.choice(["(%s)", "(%s)", "(?:%s)", "(?P<n%d>%%s)" % rnd.randrange(10 ** 6), "(?i:%s)", "(?m:%s)", "(?s:%s)"]) % t, empty


def join(rnd, d):
    out, empty = "", True
    for _ in range(rnd.choice([1, 1, 2, 3])):
        t, e = atom(rnd, d)
        if rnd.random() < .4 and not e:
            q = rnd.choice(["*", "+", "?", "{2}", "{1,2}", "{0,3}", "{2,}", "{0}"])
            if t[0] != "(" and t[0] != "[" and t[0] != "\\" and len(t) > 1:
                t = "(?:%s)" % t
            e = q[0] in "*?" or q[1:2] == "0"
            t += q + rnd.choice(["", "", "?"])
        out += t
        empty = empty and e
    return out, empty


def either(rnd, d=0):
    parts = [join(rnd, d) for _ in range(rnd.choice([1, 1, 1, 2, 3]))]
    if rnd.random() < .05:
        parts.append(("", True))
    return "|".join(p for p, _ in parts), any(e for _, e in parts)


def main():
    n, rnd = arguments(150)
    cases, calls = [], []
    while len(cases) < n:
        p, _ = either(rnd)
        fold = rnd.random() < .2
        try:
            r = re.compile(re.sub(r"\$", r"(?:\\Z)", p).replace(r"\z", r"\Z") if "(?m" not in p else p.replace(r"\z", r"\Z"), re.ASCII | (re.I if fold else 0))
        except re.error:
            continue
        if "(?m" in p and "$" in p:                               # Python's $ also stands in front of a last line end
            continue
        if ("é" in p or "ü" in p) and (fold or "(?i" in p):       # with re.ASCII Python folds letters of ASCII only
            continue
        t = "".join(rnd.choice(LETTERS) for _ in range(rnd.randrange(14)))
        want, at = [], 0                                          # behind an empty match the search goes on one character later, as in Rust and JavaScript
        while at <= len(t) and (m := r.search(t, at)):
            want.append([m[0], len(t[:m.start()].encode()), list(m.groups())])
            at = m.end() + (m.end() == m.start())
        cases.append((p, t, want))
        calls.append("all(%s, %s, %s)" % (quote(p), quote(t), str(fold).lower()))
    for i in range(n):
        p = list(either(rnd)[0])
        for _ in range(rnd.randrange(1, 4)):
            p.insert(rnd.randrange(len(p) + 1), rnd.choice("()[]{}*+?|\\^$-,.:<>=!P1é&"))
        calls.append("any(%s)" % quote("".join(p)))
    got, err = run(HEAD + "\nfn main() {\n    " + "\n    ".join(calls) + "\n}\n")
    wrong = int(len(got) != len(calls))
    if wrong:
        print(len(got), len(calls), calls[len(got)][:300], err[-700:])
    for (p, t, want), g in zip(cases, got):
        if g.startswith("Err") or json.loads(g) != want:
            wrong += 1
            if wrong < 8:
                print("%r on %r\n   gave %s\n   not  %s" % (p, t, g[:300], json.dumps(want, ensure_ascii=False)[:300]))
    print("regex: %d cases, %d wrong" % (len(calls), wrong + sum(g != "true" for g in got[n:])))
    return bool(wrong) or any(g != "true" for g in got[n:])


sys.exit(main())
