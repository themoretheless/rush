#!/usr/bin/env python3
"""check_json.py [COUNT] [SEED]   std/json.rush against Python's json

any     random texts, half of them damaged: the same ones are refused, and the others come out as Python writes them, with the digits of the source
typed   members of a structure in any order, missing, twice, unknown, of a wrong type; the expected value is made from Python's
places  a wrong value is put into a random text: path, line and column of the message are known from where it was put"""
import json
import re
import sys
from fractions import Fraction

from common import arguments, compare, damaged, quote


class Num(str):
    pass


class Twice(ValueError):
    pass


def no(_):
    raise ValueError


def members(ps):
    if len({k for k, _ in ps}) != len(ps):
        raise Twice
    return dict(ps)


def load(t):
    v = json.loads(t, object_pairs_hook=members, parse_int=Num, parse_float=Num, parse_constant=no)
    depth(v, 0)
    dump(v).encode()                                            # half of a pair: UnicodeEncodeError, which is a ValueError
    return v


def depth(v, n):
    if isinstance(v, (list, dict)):
        if n >= 128:
            raise ValueError
        for x in v.values() if isinstance(v, dict) else v:
            depth(x, n + 1)


def text(s):
    return json.dumps(str(s), ensure_ascii=False).replace("\\b", "\0").replace("\\\0", "\\\\b").replace("\0", "\\u0008").replace("\\f", "\1").replace("\\\1", "\\\\f").replace("\1", "\\u000c")


def dump(v):
    if isinstance(v, Num):
        return v
    if isinstance(v, str):
        return text(v)
    if isinstance(v, list):
        return "[" + ",".join(dump(x) for x in v) + "]"
    if isinstance(v, dict):
        return "{" + ",".join(text(k) + ":" + dump(x) for k, x in v.items()) + "}"
    return json.dumps(v)


WORDS = ["a", "name", "é", "", "a b", "x\"y", "\\", "tab\t", "\U0001f600", "line\n", "long text of many words", "\x01", "z" * 30, "$ref"]


def string(rnd):
    s = rnd.choice(WORDS)
    t = json.dumps(s, ensure_ascii=rnd.random() < .5)
    return t.replace("a", "\\u0061", 1).replace("/", "\\/") if rnd.random() < .1 else t


def number(rnd):
    return rnd.choice([str(rnd.randrange(100)), str(-rnd.getrandbits(70)), repr(rnd.uniform(-1e3, 1e3)), "0", "-0", "1e5", "2.50E-07", "0.0", "123456789012345678", "9223372036854775807", "1E+400"])


def value(rnd, d=0):
    b = rnd.choice(["", "", "", " ", "\n", " \t\r\n "])
    k = rnd.randrange(8 if d < 4 else 5)
    if k < 2:
        t = string(rnd)
    elif k < 4:
        t = number(rnd)
    elif k == 4:
        t = rnd.choice(["true", "false", "null"])
    elif k < 6:
        t = "[" + ",".join(value(rnd, d + 1) for _ in range(rnd.choice([0, 1, 2, 5]))) + b + "]"
    else:
        t = "{" + ",".join(b + string(rnd) + b + ":" + value(rnd, d + 1) for _ in range(rnd.choice([0, 1, 2, 3, 3, 20 if d == 0 else 1]))) + b + "}"
    return b + t + b


HEAD = """
struct Part { name: str, size: int, ratio: f64?, tags: List<str> = [], at: (u8, i32) = (0, 0), extra: Map<str, bool> = {} }
fn any(t: str) { print(match json.parse(t) { Ok(j) => json.stringify(j), Err(_) => "Err" }) }
fn typed(t: str, strict: bool) { print(match json.parse<Part>(t, strict) { Ok(x) => json.stringify(x), Err(_) => "Err" }) }
fn wrong(t: str) { match json.parse<List<Map<str, Part>>>(t) { Ok(_) => print("read"), Err(e) => print(e.text) } }"""


def part(v, strict):
    """The text of a Part, by the table of 9.3"""
    if not isinstance(v, dict) or strict and set(v) - set("name size ratio tags at extra".split()):
        raise ValueError

    def whole(x, lo, hi):
        if not isinstance(x, Num) or Fraction(x).denominator != 1 or not lo <= Fraction(x) <= hi:
            raise ValueError
        return str(int(Fraction(x)))

    def word(x):
        if not isinstance(x, str) or isinstance(x, Num):
            raise ValueError
        return text(x)

    def want(c):
        if not c:
            raise ValueError
    out = '{"name":%s,"size":%s' % (word(v["name"]), whole(v["size"], -2 ** 63, 2 ** 63 - 1))
    if v.get("ratio") is not None:
        want(isinstance(v["ratio"], Num) and abs(float(v["ratio"])) < 1e309)
        out += ',"ratio":' + re.sub(r"e(-?)\+?0*", r"e\1", repr(float(v["ratio"])))
    tags = v.get("tags", [])
    want(isinstance(tags, list))
    out += ',"tags":[%s]' % ",".join(word(x) for x in tags)
    at = v.get("at", [Num("0"), Num("0")])
    want(isinstance(at, list) and len(at) == 2)
    out += ',"at":[%s,%s]' % (whole(at[0], 0, 255), whole(at[1], -2 ** 31, 2 ** 31 - 1))
    extra = v.get("extra", {})
    want(isinstance(extra, dict) and all(isinstance(x, bool) for x in extra.values()))
    return out + ',"extra":{%s}}' % ",".join(text(k) + ":" + json.dumps(x) for k, x in extra.items())


def part_text(rnd):
    ps = [('"name"', string(rnd)), ('"size"', rnd.choice(["1", "-9223372036854775808", "0", "12345678901234567890", "1.0", "7", "2.5", "1e3", "12e-1", "120e-1", "1e30"]))]
    more = [('"ratio"', rnd.choice(["null", number(rnd), "0.1", "3"])), ('"tags"', "[" + ", ".join(string(rnd) for _ in range(rnd.randrange(4))) + "]"),
            ('"at"', rnd.choice(["[1,2]", "[255, -2147483648]", "[256,0]", "[1]", "[1,2,3]", "[ 0 , 7 ]"])), ('"extra"', rnd.choice(["{}", '{"a":true,"b":false}', '{"a":true,"a":false}', '{"\\u0061":true}'])),
            ('"other"', value(rnd, 3)), ('"n\\u0061me"', '"again"')]
    ps += [m for m in more if rnd.random() < (.5 if m[0][1] != "n" else .06)]
    if rnd.random() < .4:
        rnd.shuffle(ps)
    if rnd.random() < .05:
        ps.append(rnd.choice(ps))
    if rnd.random() < .05:
        ps.pop(rnd.randrange(len(ps)))
    b = rnd.choice(["", " ", "\n  "])
    return "{" + ",".join(b + k + rnd.choice([":", ": ", " :"]) + v for k, v in ps) + b + "}"


def main():
    n, rnd = arguments(150)
    cases = []
    for i in range(2 * n):
        t = value(rnd)
        if i % 2:
            t = damaged(t.encode(), rnd).decode("utf-8", "replace")
        try:
            want = dump(load(t))
        except ValueError:
            want = "Err"
        cases.append(("any(%s)" % quote(t), want))
    for i in range(n):
        t, strict = part_text(rnd), rnd.random() < .3
        if rnd.random() < .2:
            t = damaged(t.encode(), rnd).decode("utf-8", "replace")
        try:
            want = part(load(t), strict)
        except (ValueError, KeyError):
            want = "Err"
        cases.append(("typed(%s, %s)" % (quote(t), str(strict).lower()), want))
    for i in range(n // 2):
        t, path = "[", ""
        good = '{"name": "a\\"}{][,:", "size": 1}'
        k = rnd.randrange(4)
        for j in range(k):
            t += rnd.choice(["{},", '{"p": %s}, ' % good, "{ },\n", '{"é": %s,\n "q": %s},' % (good, good)])
        key = rnd.choice(["p", "é-1", "a b", "x"])
        t += "{" + rnd.choice(["", '"o":%s,\r\n' % good]) + json.dumps(key, ensure_ascii=False) + ": "
        what, bad, sub = rnd.choice([("a text", "12", "name"), ("a number", '"x y"', "size"), ("true or false", "null", "extra.k"), ("a text", "[1, 2]", "tags[1]"), ("a number", "{}", "ratio")])
        t += {"name": '{"name": ', "size": '{"name": "a", "size": ', "extra.k": '{"size": 1,\n\n"extra": {"k": ', "tags[1]": '{"name": "", "tags": ["é",', "ratio": '{"name": "a", "size":2, "ratio":'}[sub]
        line, column = t.count("\n") + 1, len(t.split("\n")[-1]) + 1
        name = key if re.fullmatch(r"[\w-]+", key, re.ASCII) else None
        path = "[%d]" % k + ("." + name if name else "[\"%s\"]" % key) + "." + sub
        cases.append(("wrong(%s)" % quote(t + bad + rnd.choice(["", "}", " x"])), "%s: expected %s, got %s (line %d, column %d)" % (path, what, bad, line, column)))
    return bool(compare("json", HEAD, cases))


sys.exit(main())
