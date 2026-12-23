#!/usr/bin/env python3
"""check_toml.py [COUNT] [SEED]   std/toml.rush against Python's tomllib (TOML 1.1): the same texts are refused, the others mean the same;
what we write from a value is read back by tomllib as that value"""
import datetime
import json
import math
import re
import sys
import tomllib

from common import arguments, compare, damaged, quote


def plain(v):
    """A value of tomllib as ours is: times are texts, inf and nan are null"""
    if isinstance(v, dict):
        return {k: plain(x) for k, x in v.items()}
    if isinstance(v, list):
        return [plain(x) for x in v]
    if isinstance(v, datetime.datetime):
        return "D" + re.sub(r"\+00:00$", "Z", v.isoformat())
    if isinstance(v, (datetime.date, datetime.time)):
        return "D" + v.isoformat()
    if isinstance(v, float) and not math.isfinite(v):
        return None
    return v


def text(v):
    return json.dumps(v, ensure_ascii=True, sort_keys=True)


KEYS = ["a", "b", "c", "d-1", "x_y", '"q r"', "'l'", "1", '""', '"\\u00e9"']
VALUES = ["1", "-17", "+3", "0", "1_000", "0xdead_BEEF", "0o17", "0b101", "1.5", "-0.25", "6.6e-3", "1e6", "+1E+2", "5_0.2_5", "inf", "-inf", "nan", "true", "false", '"s"', "'l\\n'", '"\\t\\"\\\\\\x41\\e\\U0001f600"',
          '"""\nmany\n lines"" \\\n   end"""', "'''a''b'''", '"""q""""', "''", "1979-05-27", "1979-05-27T07:32:00Z", "1979-05-27 07:32:00.5-07:00", "1979-05-27t07:32", "07:32:00", "23:59", "é", "01", "1__0", ".5", "5.", "0x", "+0x1", "1979-13-01", "24:00:00",
          "9223372036854775807", "1979-05-27T07:32:00.123456+00:30", '"\\ud800"', '"a\nb"', "tru", "1e", "--1"]


def value(rnd, d=0):
    k = rnd.randrange(12)
    if k == 0 and d < 3:
        sep = rnd.choice([",", ", ", ",\n  ", " , # c\n"])
        return "[" + rnd.choice(["", " ", "\n"]) + sep.join(value(rnd, d + 1) for _ in range(rnd.randrange(4))) + rnd.choice(["", ",", "\n"]) + "]"
    if k == 1 and d < 3:
        return "{" + ", ".join(key(rnd) + " = " + value(rnd, d + 1) for _ in range(rnd.randrange(3))) + rnd.choice(["", " ", "", ","]) + "}"
    return rnd.choice(VALUES[:31] if rnd.random() < .97 else VALUES)


def key(rnd):
    return rnd.choice([".", ".", " . "]).join(rnd.choice(KEYS[:rnd.choice([3, 10])]) for _ in range(rnd.choice([1, 1, 1, 2, 3])))


def document(rnd):
    out = ""
    for _ in range(rnd.randrange(1, 7)):
        k = rnd.randrange(9)
        if k < 5:
            out += rnd.choice(["", "", "  "]) + key(rnd) + rnd.choice([" = ", "=", "\t= "]) + value(rnd)
        elif k < 7:
            out += "[" + rnd.choice(["", " "]) + key(rnd) + "]"
        elif k < 8:
            out += "[[" + key(rnd) + "]]"
        out += rnd.choice(["", "", " # comment é", "\t#"]) + rnd.choice(["\n", "\n", "\r\n"])
    return out


HEAD = """
fn read(t: str) { print(match toml.parse(t) { Ok(j) => json.stringify(j), Err(_) => "Err" }) }
fn write(t: str) { print(json.stringify(toml.stringify(json.parse(t).unwrap()))) }"""


def main():
    from common import run
    n, rnd = arguments(150)
    cases = []
    for i in range(3 * n):
        t = document(rnd)
        if i % 3 == 2:
            t = damaged(t.encode(), rnd).decode("utf-8", "replace")
        try:
            want = plain(tomllib.loads(t))
        except ValueError:
            want = "Err"
        cases.append(("read(%s)" % quote(t), want))

    def tree(d):
        k = rnd.randrange(9 if d < 3 else 5)
        if k >= 7:
            return {rnd.choice(["a", "b", "c d", "é", "", 'q"']): tree(d + 1) for _ in range(rnd.randrange(4))}
        if k == 6:
            return [{"x": tree(d + 1)} for _ in range(rnd.randrange(3))]
        if k == 5:
            return [tree(d + 1) for _ in range(rnd.randrange(4))]
        return rnd.choice([1, -5, 2.5, True, "", "t\n\x7f\\", "é\"", 10 ** 15])
    for i in range(n):
        t = {k: tree(0) for k in rnd.sample(["a", "b", "k-1", "z z"], rnd.randrange(4))}
        cases.append(("write(%s)" % quote(json.dumps(t)), t))
    got, err = run(HEAD + "\nfn main() {\n    " + "\n    ".join(c[0] for c in cases) + "\n}\n")
    wrong = abs(len(got) - len(cases))
    taken = 0
    for (s, want), g in zip(cases, got):
        try:
            if s[0] == "w":
                back = tomllib.loads(json.loads(g))
            else:
                back = "Err" if g == "Err" else json.loads(g)
                taken += g != "Err"
                if back != "Err":                                 # our times keep the digits of the source, Python's have six or none
                    want = json.loads(text(want).replace('"D', '"')) if want != "Err" else want
                    back = json.loads(re.sub(r'(\d\d:\d\d:\d\d\.\d+)', lambda m: (m[1] + "000000")[:15], g))
            ok = text(back) == text(want)
        except ValueError as e:
            ok, back = False, repr(e)
        if not ok:
            wrong += 1
            if wrong < 12:
                print("%s\n   gave %s\n   not  %s" % (s[:300], g[:300], text(want)[:300]))
    if len(got) != len(cases):
        print("%d answers of %d %s" % (len(got), len(cases), err[-400:]))
    print("toml: %d cases, %d texts taken, %d wrong" % (len(cases), taken, wrong))
    return bool(wrong)


sys.exit(main())
